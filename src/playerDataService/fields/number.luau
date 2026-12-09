local DataStoreService = game:GetService("DataStoreService")

local generic = require("./generic")
local util = require("../util")
local replica = require("../../Replica")

type classContent = {
    _dataStore : OrderedDataStore?,
    _leaderboard : leaderboard?,
}
type classMethods<T, U> = {
    GetLeaderboard : (self : T) -> leaderboardData,
    GetLeaderboardRank : (self : T) -> number?,
    Increment : (self : T, amount : number) -> (),
    Decrement : (self : T, amount : number) -> (),
}
export type classType<T = number> = generic.classType<T> & classContent & classMethods<classType, T>
export type optionalClassType<T = number?> = generic.classType<T> & classContent & classMethods<optionalClassType, T>

type leaderboardData = {[string] : {
    userId : number,
    rank : number,
    points : number,
}}
type leaderboard = {
    path : {any},
    storeName : string,
    data : leaderboardData,
}

export type leaderboardWrapper<T> = {
    read value : T,
    __PDS_ODS_NAME : string,
}

local dataStores : {[string] : OrderedDataStore} = {}
local onLeaderboardsSync : {() -> ()} = {}

local methods = setmetatable({}, generic) :: classMethods<classType, number>
local optionalMethods = setmetatable({}, generic) :: classMethods<optionalClassType, number?>

local module = {}
module.__index = methods

module.useMock = false

local optional = {}
optional.__index = optionalMethods

local function getLeaderboardData(dataStore : OrderedDataStore) : leaderboardData
    local data : leaderboardData = {}

    local success, errmsg = pcall(function()
        local pages = dataStore:GetSortedAsync(false, 100)
        local accumulatedRank = 1

        while true do
            for rank, entry in ipairs(pages:GetCurrentPage()) do
                data[entry.key] = {
                    rank = accumulatedRank,
                    points = entry.value,
                    userId = tonumber(entry.key) :: number
                }

                accumulatedRank += 1
            end

            if not pages.IsFinished then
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
        data = getLeaderboardData(dataStore),
    }

    dataStores[storeName] = dataStore

    return leaderboard
end

module.syncLeaderboards = function(interval : number, leaderboardsReplica : replica.replicaServer)
    while task.wait(interval) do
        for dataStoreName, dataStore in pairs(dataStores) do
            local data = getLeaderboardData(dataStore)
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
        end

        leaderboardsReplica:FireAllClients()

        for _, callback in ipairs(onLeaderboardsSync) do
            callback()
        end
    end
end

module.onLeaderboardsSync = function(callback : () -> ())
    table.insert(onLeaderboardsSync, callback)
end

module.initClientLeaderboardsSyncListener = function(leaderboardsReplica : replica.replicaClient)
    leaderboardsReplica.OnClientEvent:Connect(function()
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

local function new(
    value : number | number?,
    replicaContext : util.replicaContext,
    key : any,
    parent : util.dataHandler?,
    rawDataWrapper : util.rawDataWrapper<number> | util.rawDataWrapper<number?>,
    metatable : any?
) : classType | optionalClassType
    local self : optionalClassType
    
    self = setmetatable(
        generic.new(value, replicaContext, key, parent, rawDataWrapper) :: {},
        metatable
    ) :: optionalClassType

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

    if not module.useMock and replicaContext.type == "server" and self._dataStore then
        local dataStore = self._dataStore

        local function write(value : number?)
            task.spawn(function()
                local success, errmsg = pcall(function()
                    if value then
                        dataStore:SetAsync(`{replicaContext.player.UserId}`, value)
                    else
                        dataStore:RemoveAsync(`{replicaContext.player.UserId}`)
                    end
                end)

                if success then
                    self._rawDataWrapper.__PDS_FAILED_LD_WRITE = nil
                else
                    self._rawDataWrapper.__PDS_FAILED_LD_WRITE = true

                    warn(errmsg)
                end
            end)
        end

        self._onSet = write
        self._onDestroyedInheritor = function()
            write(nil)
        end

        write(self._rawDataWrapper.value)
    end

    return self
end

module.new = function(value : number, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<number>) : classType
    return new(value, replicaContext, key, parent, rawDataWrapper, module) :: any
end

module.newOptional = function(value : number?, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<number?>) : optionalClassType
    return new(value, replicaContext, key, parent, rawDataWrapper, optional) :: any
end

local function getLeaderboard(self : classType | optionalClassType) : leaderboardData
    if self._leaderboard then
        return self._leaderboard.data
    else
        error("No leaderboard found, are you sure its template value is correctly configured?")
    end
end
methods.GetLeaderboard = getLeaderboard
optionalMethods.GetLeaderboard = getLeaderboard

local function getLeaderboardRank(self : classType | optionalClassType) : number?
    if self._leaderboard then
        if self._replicaContext then
            local leaderboardPlayerData = self._leaderboard.data[`{self._replicaContext.player.UserId}`]

            return leaderboardPlayerData and leaderboardPlayerData.rank or nil
        else
            error("This data handler has been destroyed")
        end
    else
        error("No leaderboard found, are you sure its template value is correctly configured?")
    end
end
methods.GetLeaderboardRank = getLeaderboardRank
optionalMethods.GetLeaderboardRank = getLeaderboardRank

methods.Increment = function(self : classType, amount : number)
    self:Set(self._value + amount)
end

methods.Decrement = function(self : classType, amount : number)
    self:Set(self._value - amount)
end

optionalMethods.Increment = function(self : optionalClassType, amount : number)
    local value = self._value

    if value ~= nil then
        self:Set(value + amount)
    else
        error("Value is nil")
    end
end

optionalMethods.Decrement = function(self : optionalClassType, amount : number)
    local value = self._value

    if value ~= nil then
        self:Set(value - amount)
    else
        error("Value is nil")
    end
end

return module
