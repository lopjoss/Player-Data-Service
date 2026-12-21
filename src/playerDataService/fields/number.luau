local DataStoreService = game:GetService("DataStoreService")

local generic = require("./generic")
local util = require("../util")
local replica = require("../../Replica")

type classContent = {
    _dataStore : OrderedDataStore?,
    _leaderboard : leaderboard?,
}
export type classMethods<T, U> = {
    GetLeaderboardAsync : (self : U, size : number?) -> {leaderboardEntry},
    GetLeaderboardRankAsync : (self : U) -> number?,
    Increment : (self : U, amount : number) -> (),
    Decrement : (self : U, amount : number) -> (),
}
export type publicClassType<T> = generic.publicClassType<T> & classMethods<T, publicClassType<T>>
export type classType<T> = generic.classType<T> & classContent & classMethods<T, classType<T>>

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

local dataStores : {[string] : OrderedDataStore} = {}
local onLeaderboardsSync : {() -> ()} = {}

local methods = setmetatable({}, generic) :: classMethods<number?, classType<number?>>

local module = {}
module.__index = methods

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

    dataStores[storeName] = dataStore

    return leaderboard
end

module.syncLeaderboards = function(interval : number, maxLeaderboardEntries : number, leaderboardsReplica : replica.replicaServer)
    while true do
        for dataStoreName, dataStore in pairs(dataStores) do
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

module.processDataTemplate = function(data : {[any] : any}, leaderboardsReplica : replica.replicaServer, path : {any}?)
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
                    module.processDataTemplate(value, leaderboardsReplica, path)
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

module.new = function<T>(
    value : T,
    replicaContext : util.replicaContext,
    key : any,
    parent : util.dataHandler?,
    rawDataWrapper : util.rawDataWrapper<T> | util.rawDataWrapper<T>,
    failedLDDeletions : {string}?
) : classType<T>
    local self : classType<T>
    
    self = setmetatable(
        generic.new(value, replicaContext, key, parent, rawDataWrapper) :: {},
        module
    ) :: classType<T>

    local path = util.solvePath(self)

    for dataStoreName, leaderboard in pairs(replicaContext.leaderboardsReplica.Data :: {[string] : leaderboard}) do
        if #path == #leaderboard.path * 2 then
            for i = 1, #path, 2 do
                if path[i] == leaderboard.path[(i + 1) / 2] then
                    if i == #path - 1 then
                        self._leaderboard = leaderboard

                        if replicaContext.type == "server" then
                            self._dataStore = dataStores[dataStoreName]
                        end

                        break
                    end
                else
                    break
                end
            end
        end
    end

    if not module.useMock and replicaContext.type == "server" and failedLDDeletions and self._leaderboard and self._dataStore then
        local dataStore = self._dataStore
        local storeName = self._leaderboard.storeName

        local function onSet(value : number?)
            local index = table.find(failedLDDeletions, storeName)
    
            if index then
                table.remove(failedLDDeletions, index)
            end

            task.spawn(module.writeLeaderboard, replicaContext.player, dataStore, storeName, value)
        end

        self._onSet = onSet
        self._onDestroyedInheritor = function()
            table.insert(failedLDDeletions, storeName)

            task.spawn(function()
                local success = module.writeLeaderboard(replicaContext.player, dataStore, storeName)
            
                if success then
                    local index = table.find(failedLDDeletions, storeName)
        
                    if index then
                        table.remove(failedLDDeletions, index)
                    end
                end
            end)
        end

        onSet(self._rawDataWrapper.value)
    end

    return self
end

methods.GetLeaderboardAsync = function(self : classType<number?>, size : number?) : {leaderboardEntry}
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

methods.GetLeaderboardRankAsync = function(self : classType<number?>) : number?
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

methods.Increment = function(self : classType<number?>, amount : number)
    local value = self._value

    if value ~= nil then
        self:Set(value + amount)
    else
        error("Value is nil")
    end
end

methods.Decrement = function(self : classType<number?>, amount : number)
    local value = self._value

    if value ~= nil then
        self:Set(value - amount)
    else
        error("Value is nil")
    end
end

return module
