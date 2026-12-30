local DataStoreService = game:GetService("DataStoreService")

local signal = require("../Signal")
local util = require("./util")
local replica = require("../Replica")

local orderedDataStores : {[string] : OrderedDataStore} = {}
local onLeaderboardsSync : {() -> ()} = {}

type transformPlayerDataField<T, U, V> = (value : V, key : T, parent : any, fromReplica : boolean?) -> (U, util.rawDataWrapper<V>)

type leaderboardEntry = {
    userId : number,
    rank : number,
    points : number,
}

type leaderboard = {
    path : {any},
    storeName : string,
    data : {[string] : leaderboardEntry},
    synced : boolean,
    pending : {thread},
}

export type leaderboardWrapper<T> = {
    read value : T,
    __PDS_ODS_NAME : string,
}

type genericClassMethods<T, U> = {
    SetValue : (self : U, value : T) -> (),
    OnValueChanged : (self : U) -> signal.classType<T, T>,
    GetRawValue : (self : U) -> T,
}
export type genericClassType<T> = genericClassMethods<T, genericClassType<T>>

type booleanClassMethods<T> = {
    Toggle : (self : T) -> ()
}
export type booleanClassType<T> = genericClassType<T> & booleanClassMethods<booleanClassType<T>>

type numberClassMethods<T> = {
    GetLeaderboardAsync : (self : T, size : number?) -> {leaderboardEntry},
    GetLeaderboardRankAsync : (self : T) -> number?,
    Increment : (self : T, amount : number) -> (),
    Decrement : (self : T, amount : number) -> (),
}
export type numberClassType<T> = genericClassType<T> & numberClassMethods<numberClassType<T>>

type tableClassMethods<T, U, V, W> = {
    GetEntry : (self : W, key : T) -> U?,
    OnEntryAdded : (self : W) -> signal.classType<U, T>,
    OnEntryRemoved : (self : W) -> signal.classType<U, T>,
    Iterate : (self : W) -> () -> (T?, U),
    ReplaceAll : (self : W, value : {[T] : V}) -> W,
    GetRawTable : (self : W) -> util.unwrap<{[T] : V}>,

    -- dictionary
    SetInDict : (self : W, key : T, value : V) -> U,
    DeleteFromDict : (self : W, key : T) -> U?,

    -- array
    InsertInArray : (self : W, value : V, position : number?) -> U,
    RemoveFromArray : (self : W, position : number?) -> U?,
    FindInArray : (self : W, needle : U | V, init : number?) -> number?
}
export type tableClassType<T, U, V> = tableClassMethods<T, U, V, tableClassType<T, U, V>>

type optionalTableWrapperClassMethods<T, U, V> = {
    GetTable : (self : V) -> U?,
    SetTable : (self : V, value : T?) -> V,
    OnTableChanged : (self : V) -> signal.classType<U?>,
}
export type optionalTableWrapperClassType<T, U> = optionalTableWrapperClassMethods<T, U, optionalTableWrapperClassType<T, U>>

-- value, handler, tableKey, tableHandler, tableValue
type classContent<T, U, V, W, X> = {
    -- generic
    _value : T,
    _onGenericChangedSignal : signal.classType<T, T>?,
    _replicaContext : util.replicaContext?,
    _genericReplicaConnection : replica.replicaConnection?,
    _parent : any?,
    _key : any,
    _onPathChanged : (() -> ())?,
    _rawDataWrapper : util.rawDataWrapper<T>,
    _onDestroyed : (() -> ())?,
    _writeLeaderboard : ((value : T) -> ())?,

    -- number
    _ordereddataStore : OrderedDataStore?,
    _leaderboard : leaderboard?,

    -- table
    _onEntryAddedSignal : signal.classType<W, V>?,
    _onEntryRemovedSignal : signal.classType<W, V>?,
    _transformPlayerDataField : transformPlayerDataField<V, W, X>,
    _tableReplicaConnection : replica.replicaConnection?,

    -- optional table
    _onOptionalTableChangedSignal : signal.classType<U?>?,
}

local module = {}
module.__index = function<T, U, V, W, X>(self : classContent<T, U, V, W, X>, key : any) : any
    local method = (module :: any)[key]

    if method ~= nil then
        return method
    end

    local value = rawget(self :: any, "_value")

    return typeof(value) == "table" and (value :: {[V] : W})[key] or nil
end

export type classType<T = any, U = any, V = any, W = classType, X = any> = setmetatable<
    typeof({} :: classContent<T, U, V, W, X>),
    typeof({__index = module})
>

module.useMock = false
module.leaderboardWrites = {} :: {[Player] : {[string] : {pending : {thread}, writing : boolean}}}

local function getLeaderboardData(dataStore : OrderedDataStore, maxLeaderboardEntries : number) : {[string] : leaderboardEntry}
    local data : {[string] : leaderboardEntry} = {}

    local success, errmsg = pcall(function()
        local pages = dataStore:GetSortedAsync(false, math.min(maxLeaderboardEntries, 100))
        local entries = 0

        while true do
            for rank, entry in ipairs(pages:GetCurrentPage()) do
                if entries < maxLeaderboardEntries then
                    data[entry.key] = {
                        rank = entries + 1,
                        points = entry.value,
                        userId = tonumber(entry.key) :: number
                    }

                    entries += 1
                end
            end

            if entries < maxLeaderboardEntries and not pages.IsFinished then
                pages:AdvanceToNextPageAsync()
            else
                break
            end
        end
    end)

    if not success then
        warn(errmsg)
    end

    return data
end

local function createLeaderboard(storeName : string, path : {any}) : leaderboard
    local dataStore = DataStoreService:GetOrderedDataStore(storeName)
    local leaderboard : leaderboard = {
        path = path,
        storeName = storeName,
        data = {},
        synced = false,
        pending = {},
    }

    orderedDataStores[storeName] = dataStore

    return leaderboard
end

module.syncLeaderboards = function(interval : number, maxLeaderboardEntries : number, leaderboardsReplica : replica.replicaServer)
    while true do
        for dataStoreName, dataStore in pairs(orderedDataStores) do
            local data = getLeaderboardData(dataStore, maxLeaderboardEntries)
            local leaderboard : leaderboard = leaderboardsReplica.Data[dataStoreName]
            local changes = {}

            for userId, entry in pairs(data) do
                local previousEntry = leaderboard.data[userId]

                if not previousEntry or entry.rank ~= previousEntry.rank or entry.points ~= previousEntry.points then
                    changes[userId] = entry
                end
            end

            if next(changes) then
                leaderboardsReplica:SetValues({dataStoreName, "data"}, changes)
            end

            for userId, _ in pairs(leaderboard.data) do
                if not data[userId] then
                    leaderboardsReplica:Set({dataStoreName, "data", `{userId}`}, nil)
                end
            end

            if not leaderboard.synced then
                leaderboard.synced = true

                for _, thread in ipairs(leaderboard.pending) do
                    task.spawn(thread, data)
                end
            end
        end

        leaderboardsReplica:FireAllClients()

        for _, callback in ipairs(onLeaderboardsSync) do
            callback()
        end

        task.wait(interval)
    end
end

module.onLeaderboardsSync = function(callback : () -> ())
    table.insert(onLeaderboardsSync, callback)
end

module.initClientLeaderboardsSyncListener = function(leaderboardsReplica : replica.replicaClient)
    leaderboardsReplica.OnClientEvent:Connect(function()
        for _, leaderboard : leaderboard in pairs(leaderboardsReplica.Data) do
            if not leaderboard.synced then
                leaderboard.synced = true

                for _, thread in ipairs(leaderboard.pending) do
                    task.spawn(thread, leaderboard.data)
                end
            end
        end

        for _, callback in ipairs(onLeaderboardsSync) do
            callback()
        end
    end)
end

module.initLeaderboards = function(data : {[any] : any}, leaderboardsReplica : replica.replicaServer, path : {any}?)
    path = path or {}

    for key, value in pairs(data) do
        local path = table.clone(path)

        table.insert(path, key)

        if type(value) == "table" then
            local leaderboardWrapper : leaderboardWrapper<any>? = type(value) == "table" and value.__PDS_ODS_NAME and value
            local templateWrapper : util.rawDataWrapper<any>? = type(value) == "table" and value.__PDS_ID and value

            if not leaderboardWrapper then
                value = templateWrapper and templateWrapper.value or value

                if type(value) == "table" then
                    module.initLeaderboards(value, leaderboardsReplica, path)
                end
            else
                data[key] = leaderboardWrapper.value

                leaderboardsReplica:Set({leaderboardWrapper.__PDS_ODS_NAME}, createLeaderboard(
                    leaderboardWrapper.__PDS_ODS_NAME,
                    path
                ))
            end
        end
    end
end

module.initPlayerLeaderboardWrites = function(player : Player, leaderboardsReplica : replica.replicaServer)
    module.leaderboardWrites[player] = {}

    for storeName, _ in pairs(leaderboardsReplica.Data) do
        module.leaderboardWrites[player][storeName] = {
            pending = {},
            writing = false
        }
    end
end

module.cleanUpPlayerLeaderboardWrites = function(player : Player)
    local leaderboardWrites = module.leaderboardWrites[player]

    if leaderboardWrites then
        for _, leaderboardWrites in pairs(leaderboardWrites) do
            for _, thread in ipairs(leaderboardWrites.pending) do
                task.spawn(thread, false)
            end

            leaderboardWrites.pending = {}
        end

        module.leaderboardWrites[player] = nil
    end
end

module.writeLeaderboard = function(player : Player, dataStore : OrderedDataStore, storeName : string, value : number?) : boolean
    local leaderboardWrites = module.leaderboardWrites[player][storeName]

    if leaderboardWrites then
        if leaderboardWrites.writing then
            table.insert(leaderboardWrites.pending, coroutine.running())
    
            if not coroutine.yield<<(), (boolean)>>() then
                return false
            end
        end
    
        leaderboardWrites.writing = true
    
        local success = pcall(function()
            if value then
                dataStore:SetAsync(`{player.UserId}`, value)
            else
                dataStore:RemoveAsync(`{player.UserId}`)
            end
        end)
    
        leaderboardWrites.writing = false
    
        for i, thread in ipairs(leaderboardWrites.pending) do
            task.spawn(thread, i == #leaderboardWrites.pending)
        end
    
        leaderboardWrites.pending = {}
    
        return success
    else
        return false
    end
end

module.new = function<T, U, V, W, X>(
    value : T,
    replicaContext : util.replicaContext,
    key : any,
    parent : any?,
    rawDataWrapper : util.rawDataWrapper<T>,
    transformPlayerDataField : transformPlayerDataField<V, W, X>,
    failedLDDeletions : {string}?
) : classType<T, U, V, W, X>
    local classContent : classContent<T, U, V, W, X> = {
        _value = value,
        _onGenericChangedSignal = nil,
        _replicaContext = replicaContext,
        _key = key,
        _parent = parent,
        _rawDataWrapper = rawDataWrapper,
        _transformPlayerDataField = transformPlayerDataField
    }
    local self = setmetatable(classContent, module :: any) :: classType<T, U, V, W, X>
    
    self._onDestroyed = function()
        if self._onGenericChangedSignal then
            self._onGenericChangedSignal:Destroy()
        end

        if self._onEntryAddedSignal then
            self._onEntryAddedSignal:Destroy()
        end

        if self._onEntryRemovedSignal then
            self._onEntryRemovedSignal:Destroy()
        end

        if self._onOptionalTableChangedSignal then
            self._onOptionalTableChangedSignal:Destroy()
        end

        if not module.useMock and failedLDDeletions and self._ordereddataStore and self._leaderboard then
            local storeName = self._leaderboard.storeName
            local orderedDataStore = self._ordereddataStore
            local failedLDDeletions = failedLDDeletions

            table.insert(failedLDDeletions, storeName)
    
            task.spawn(function()
                local success = module.writeLeaderboard(replicaContext.player, orderedDataStore, storeName)
            
                if success then
                    local index = table.find(failedLDDeletions, storeName)
        
                    if index then
                        table.remove(failedLDDeletions, index)
                    end
                end
            end)
        end
    end

    local path = self:_SolvePath()

    for dataStoreName, leaderboard in pairs(replicaContext.leaderboardsReplica.Data :: {[string] : leaderboard}) do
        if #path == #leaderboard.path * 2 then
            for i = 1, #path, 2 do
                if path[i] == leaderboard.path[(i + 1) / 2] then
                    if i == #path - 1 then
                        self._leaderboard = leaderboard

                        if replicaContext.type == "server" then
                            self._ordereddataStore = orderedDataStores[dataStoreName]
                        end

                        break
                    end
                else
                    break
                end
            end
        end
    end

    if not module.useMock and replicaContext.type == "server" and failedLDDeletions and self._leaderboard and self._ordereddataStore then
        local dataStore = self._ordereddataStore
        local storeName = self._leaderboard.storeName

        local function onSet(value : number?)
            local index = table.find(failedLDDeletions, storeName)
    
            if index then
                table.remove(failedLDDeletions, index)
            end

            task.spawn(module.writeLeaderboard, replicaContext.player, dataStore, storeName, value)
        end

        self._writeLeaderboard = onSet

        onSet(self._rawDataWrapper.value)
    end

    if replicaContext.type == "client" then
        local function onPathChanged()
            path = self:_SolvePath()

            if self._genericReplicaConnection then
                self._genericReplicaConnection:Disconnect()
            end

            if self._tableReplicaConnection then
                self._tableReplicaConnection:Disconnect()
            end
    
            self._genericReplicaConnection = replicaContext.replica:OnSet(path, function(value, _, isGenericSetOp : boolean?)
                if isGenericSetOp then
                    self:SetValue(value, true)
                end
            end)
            self._tableReplicaConnection = replicaContext.replica:OnChange(function(action, onChangedPath, value, key, isGenericSetOp : boolean?, isTableSetOp : boolean?)
                if action == "Set" and isTableSetOp or action == "TableInsert" or action == "TableRemove" then
                    if #path + 1 == #onChangedPath or #path == #onChangedPath then
                        for i, key in ipairs(path) do
                            if key ~= onChangedPath[i] then
                                return
                            end
                        end

                        if action == "TableInsert" then
                            self:InsertInArray(value, key, true)
                        elseif action == "TableRemove" then
                            self:RemoveFromArray(key, true)
                        elseif action == "Set" then
                            if #path + 1 == #onChangedPath then
                                key = onChangedPath[#onChangedPath]

                                if value ~= nil then
                                    self:SetInDict(key, value, true)
                                else
                                    self:DeleteFromDict(key)
                                end
                            else
                                self:ReplaceAll(value, true)
                            end
                        end
                    end
                elseif action == "Set" and not isGenericSetOp and not isTableSetOp and #path == #onChangedPath then
                    for i, key in ipairs(path) do
                        if key ~= onChangedPath[i] then
                            return
                        end
                    end

                    self:SetTable(value, true)
                end
            end)
        end

        onPathChanged()

        self._onPathChanged = onPathChanged
    end

    return self
end

module._SolvePath = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, useTableIds : boolean?) : ({any}, util.replicaContext)
    local path = {}
    local parent = self

    while parent do
        if parent._replicaContext then
            if not useTableIds then
                table.insert(path, 1, "value")
                table.insert(path, 1, parent._key)
            else
                table.insert(path, 1, parent._rawDataWrapper.__PDS_ID)
            end

            parent = parent._parent
        else
            error("Failed to complete operation on data handler, did you delete this data handler previously?")
        end
    end

    return path, self._replicaContext :: util.replicaContext
end

module._Destroy = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, dontDestroyChildren : boolean?)
    if 
        self._replicaContext
        and self._replicaContext.type == "client"
    then
        if self._genericReplicaConnection then
            self._genericReplicaConnection:Disconnect()
        end

        if self._tableReplicaConnection then
            self._tableReplicaConnection:Disconnect()
        end
    end

    self._replicaContext = nil

    if self._onDestroyed then
        self._onDestroyed()
    end

    if not dontDestroyChildren then
        local _, table_ = self:_IsTable()

        if table_ then
            for key, handler in pairs(table_ :: {[V] : classType}) do
                handler:_Destroy()
            end
        end
    end
end

module.SetValue = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, value : T, _fromReplica : boolean?)
    local path, replicaContext = self:_SolvePath()
    local previousValue = self._value

    if not _fromReplica then
        value = util.deepCopy(value)
    end

    self._value = value

    if replicaContext.type == "server" then
        replicaContext.replica:Set(path, value, true)
    else
        self._rawDataWrapper.value = value
    end

    if self._writeLeaderboard then
        self._writeLeaderboard(value)
    end

    if self._onGenericChangedSignal then
        self._onGenericChangedSignal:Fire(util.deepCopy(value), util.deepCopy(previousValue))
    end
end

module.OnValueChanged = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : signal.classType<T, T>
    if self._onGenericChangedSignal then
        return self._onGenericChangedSignal
    else
        local signal = signal.new()

        self._onGenericChangedSignal = signal

        return signal
    end
end

module.GetRawValue = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : T
    return util.deepCopy(self._value)
end

module.GetLeaderboardAsync = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, size : number?) : {leaderboardEntry}
    if self._leaderboard then
        local leaderboardData : {[string] : leaderboardEntry}
        local ordered : {leaderboardEntry} = {}

        if self._leaderboard.synced then
            leaderboardData = self._leaderboard.data
        else
            table.insert(self._leaderboard.pending, coroutine.running())
            
            leaderboardData = coroutine.yield<<(), ({[string] : leaderboardEntry})>>()
        end

        for _, entry in pairs(leaderboardData) do
            if not size or entry.rank <= size then
                ordered[entry.rank] = entry
            end
        end
        
        return ordered
    else
        error("No leaderboard found, are you sure its template value is correctly configured?")
    end
end

module.GetLeaderboardRankAsync = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : number?
    if self._leaderboard then
        if self._replicaContext then
            if not self._leaderboard.synced then
                table.insert(self._leaderboard.pending, coroutine.running())

                coroutine.yield()
            end

            local leaderboardPlayerData = self._leaderboard.data[`{self._replicaContext.player.UserId}`]

            return leaderboardPlayerData and leaderboardPlayerData.rank or nil
        else
            error("This data handler has been destroyed")
        end
    else
        error("No leaderboard found, are you sure its template value is correctly configured?")
    end
end

module.Increment = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, amount : number)
    local value = self._value

    if value ~= nil then
        self:SetValue((value + amount) :: T)
    else
        error("Value is nil")
    end
end

module.Decrement = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, amount : number)
    local value = self._value

    if value ~= nil then
        self:SetValue((value - amount) :: T)
    else
        error("Value is nil")
    end
end

module.Toggle = function<T, U, V, W, X>(self : classType<T, U, V, W, X>)
    self:SetValue((not self._value) :: T)
end

module._IsTable = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : (boolean, {[V] : W}?)
    local table_ = (
        typeof(self._value) == "table"
        and not self._rawDataWrapper.__PDS_IS_COMPOSITE
        and self._value
        or nil
    ) :: {[V] : W}?

    if table_ or self._rawDataWrapper.__PDS_OPTIONAL_TYPE == "table" then
        return true, table_
    else 
        return false, nil
    end
end

module.OnEntryAdded = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : signal.classType<W, V>
    if self._onEntryAddedSignal then
        return self._onEntryAddedSignal
    else
        local signal = signal.new()

        self._onEntryAddedSignal = signal

        return signal
    end
end

module.OnEntryRemoved = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : signal.classType<W, V>
    if self._onEntryRemovedSignal then
        return self._onEntryRemovedSignal
    else
        local signal = signal.new()

        self._onEntryRemovedSignal = signal

        return signal
    end
end

module.Iterate = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : () -> (V?, W)
    local key : V? = nil

    return function()
        local value : W
        key, value = next(self._value :: {[V] : W}, key)

        return key, value
    end
end

module.ReplaceAll = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, value : {[V] : X}?, _fromReplica : boolean?) : classType<T, U, V, W, X>
    if self._replicaContext then
        if value then
            local removed : {[V] : W} = {}
            local table_ : {[V] : classType} = self._value

            if table_ then
                for key, handler in pairs(table_) do
                    handler:_Destroy()
    
                    removed[key] = handler
                end
            end

            local path = self:_SolvePath()
            local handlers : {[V] : W} = {}
            local rawData : {[V] : util.rawDataWrapper<X>} = {}

            for key, value in pairs(value) do
                local handler, rawDataWrapper = self._transformPlayerDataField(value, key, self, _fromReplica)
    
                handlers[key] = handler
                rawData[key] = rawDataWrapper
            end

            self._value = handlers :: T

            if self._replicaContext.type == "server" then
                self._replicaContext.replica:Set(path, rawData, nil, true)
            else
                self._rawDataWrapper.value = rawData :: T
            end

            if self._onEntryRemovedSignal then
                for key, handler in pairs(removed) do
                    self._onEntryRemovedSignal:Fire(handler, key)
                end
            end
                
            if self._onEntryAddedSignal then
                for key, handler in pairs(handlers) do
                    self._onEntryAddedSignal:Fire(handler, key)
                end
            end
        end
    end

    return self
end

module.GetEntry = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, key : V) : W?
    return (self._value :: {[V] : W})[key]
end

module.GetRawTable = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : {[V] : X}
    return util.unwrap<<util.rawDataWrapper<{[V] : util.rawDataWrapper<X>}>>>(self._rawDataWrapper :: any)
end

-- dictionary module

module.SetInDict = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, key : V, value : X, _fromReplica : boolean?) : W
    local table_ : {[V] : classType} = self._value
    local previousValue = table_[key]
    
    if previousValue ~= nil then
        previousValue:_Destroy()
    end
    
    local path, replicaContext = self:_SolvePath()
    local handler, rawDataWrapper = self._transformPlayerDataField(value, key, self, _fromReplica)

    table_[key] = handler

    if replicaContext.type == "server" then
        table.insert(path, key)

        replicaContext.replica:Set(path, rawDataWrapper, nil, true)
    else
        local rawDataTable = self._rawDataWrapper.value :: {[V] : util.rawDataWrapper<X>}

        rawDataTable[key] = rawDataWrapper
    end

    if previousValue ~= nil then
        if self._onEntryRemovedSignal then
            self._onEntryRemovedSignal:Fire(previousValue :: W, key)
        end
    end

    if self._onEntryAddedSignal then
        self._onEntryAddedSignal:Fire(handler, key)
    end

    return handler
end

module.DeleteFromDict = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, key : V) : W?
    local table_ : {[V] : W} = self._value
    local removed : classType = table_[key]

    if removed ~= nil then
        local path, replicaContext = self:_SolvePath()

        if replicaContext.type == "server" then
            table.insert(path, key)

            replicaContext.replica:Set(path, nil, nil, true)
        else
            local rawDataTable = self._rawDataWrapper.value :: {[V] : util.rawDataWrapper<X>}

            if rawDataTable[key] ~= nil then
                rawDataTable[key] = nil
            end
        end

        table_[key] = nil

        removed:_Destroy()

        if self._onEntryRemovedSignal then
            self._onEntryRemovedSignal:Fire(removed :: W, key)
        end
    end

    return removed
end

-- array module

module._UpdateKeys = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, startIndex : number)
    local table_ : {classType} = self._value

    if startIndex <= #table_ then
        local function updatePath(handler : classType, key : number?)
            if key then
                handler._key = key
            end
    
            local onPathChanged = handler._onPathChanged
            local _, table_ = handler:_IsTable()
            
            if onPathChanged then
                onPathChanged()
            end

            if onPathChanged and table_ then
                for _, child in pairs(table_ :: {[any] : classType}) do
                    updatePath(child)
                end
            end
        end
    
        for key = startIndex, #table_ do
            updatePath(table_[key], key)
        end
    end
end

module.InsertInArray = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, value : X, position : number?, _fromReplica : boolean?) : W
    local path, replicaContext = self:_SolvePath()
    local table_ : {W} = self._value

    position = position and math.floor(position)
    position = position and (if position > #table_ then #table_ + 1
        elseif position <= 0 then 1 else position) or #table_ + 1
    
    local handler, rawDataWrapper = self._transformPlayerDataField(value, position :: V, self, _fromReplica)
    table.insert(table_, position, handler)
    
    if replicaContext.type == "server" then
        replicaContext.replica:TableInsert(path, rawDataWrapper, position)
    elseif not _fromReplica then
        local rawDataTable = self._rawDataWrapper.value :: {util.rawDataWrapper<X>}

        table.insert(rawDataTable, position, rawDataWrapper)
    end
    
    self:_UpdateKeys(position + 1)

    if self._onEntryAddedSignal then
        self._onEntryAddedSignal:Fire(handler, position :: V)
    end

    return handler
end

module.RemoveFromArray = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, position : number?, _fromReplica : boolean?) : W?
    local table_ : {W} = self._value

    if #table_ > 0 then
        local path, replicaContext = self:_SolvePath()
        
        position = position and math.floor(position)
        position = position and (if position > #table_ then #table_
            elseif position <= 0 then 1 else position) or #table_
            
        local removed : classType? = table.remove(table_, position)

        if replicaContext.type == "server" then
            replicaContext.replica:TableRemove(path, position)
        elseif not _fromReplica then
            local rawDataTable = self._rawDataWrapper.value :: {util.rawDataWrapper<X>}

            table.remove(rawDataTable, position)
        end
        
        if removed ~= nil then        
            removed:_Destroy()

            self:_UpdateKeys(position)

            if self._onEntryRemovedSignal then
                self._onEntryRemovedSignal:Fire(removed :: W, position :: V)
            end
        end

        return removed
    end

    return nil
end

module.FindInArray = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, needle : W | X, init : number?) : number?
    local table_ : {W} = self._value
    local index = table.find(table_, needle, init)

    if not index then
        local rawTable = self._rawDataWrapper.value :: {util.rawDataWrapper<X>}
        local id = type(needle) == "table" and (needle :: util.rawDataWrapper<X>).__PDS_ID or nil
        local bytes = type(needle) == "buffer" and buffer.tostring(needle :: buffer)

        for i = init or 1, #table_ do
            local rawDataWrapper = rawTable[i]
            local value = rawDataWrapper.value

            if value == needle or rawDataWrapper.__PDS_ID == id
                or (
                    bytes and type(value) == "buffer"
                    and buffer.len(value :: buffer) == #bytes
                    and buffer.tostring(value :: buffer) == bytes
                )
            then
                index = i
    
                break
            end
        end
    end

    return index
end

module.SetTable = function<T, U, V, W, X>(self : classType<T, U, V, W, X>, value : T?, _fromReplica : boolean?) : classType<T, U, V, W, X>
    if self._replicaContext then
        local removed : {[any] : any} = {}
        local table_ : {[any] : classType}? = self._value

        if table_ then
            for key, handler in pairs(table_) do
                handler:_Destroy()

                removed[key] = handler
            end
        end

        local path = self:_SolvePath()
        local rawData : {[any] : util.rawDataWrapper<X>}? = if value ~= nil then {} else nil
        
        if rawData then
            local handlers : {[any] : any} = {}

            for key, value in pairs(value :: {[any] : any}) do
                local handler, rawDataWrapper = self._transformPlayerDataField(value, key, self, _fromReplica)
    
                handlers[key] = handler
                rawData[key] = rawDataWrapper
            end

            self._value = handlers :: T
        else
            self._value = nil :: T
        end

        if self._replicaContext.type == "server" then
            self._replicaContext.replica:Set(path, rawData)
        else
            self._rawDataWrapper.value = rawData :: T
        end

        if self._onOptionalTableChangedSignal then
            self._onOptionalTableChangedSignal:Fire(self:GetTable())
        end
    end

    return self
end

module.GetTable = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : U?
    return self._value ~= nil and self or nil
end

module.OnTableChanged = function<T, U, V, W, X>(self : classType<T, U, V, W, X>) : signal.classType<U?>
    if self._onOptionalTableChangedSignal then
        return self._onOptionalTableChangedSignal
    else
        local signal = signal.new()

        self._onOptionalTableChangedSignal = signal

        return signal
    end
end

return module
