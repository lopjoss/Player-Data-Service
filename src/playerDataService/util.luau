local RunService = game:GetService("RunService")

local replica = require("../Replica")

local module = {}

export type rawDataWrapper<T, U = string?> = {
    read value : T,
    __PDS_ID : string,
    __PDS_OPTIONAL_TYPE : U,
}
export type replicaContext = {
    type : "server",
    replica : replica.replicaServer,
    player : Player,
    leaderboardsReplica : replica.replicaServer,
} | {
    type : "client",
    replica : replica.replicaClient,
    player : Player,
    leaderboardsReplica : replica.replicaClient,
}
export type dataHandler = {
    _parent : dataHandler?,
    _key : any,
    _rawDataWrapper : rawDataWrapper<any>,
    _replicaContext : replicaContext?,
    _replicaConnection : replica.replicaConnection?,
    _onPathChanged : (() -> ())?,
    _onDestroyed : (() -> ())?,
}

export type function unwrap(type : type) : type
    local function getUnwrapped(value : type, recursive : boolean?) : type
        if value:is("union") then
            value = value:components()[1]
        end

        if value:is("table") then
            local optionalType = value:readproperty(types.singleton("__PDS_OPTIONAL_TYPE"))
            local isOptional = optionalType and optionalType:is("singleton") and true

            value = value:readproperty(types.singleton("__PDS_ID"))
                and value:readproperty(types.singleton("value")) :: type
                or value

            if recursive and value:is("table") and (not isOptional or optionalType and optionalType:value() ~= "any") then
                value = unwrap(value)
            end

            return isOptional and types.optional(value) or value
        else
            return value
        end
    end

    local write = getUnwrapped(types.copy(type))
    local indexer = write:readindexer()

    if indexer then
        write:setindexer(indexer.index, getUnwrapped(indexer.result, true))
    end

    for key, value in pairs(write:properties()) do
        if value.read then
            write:setproperty(key, getUnwrapped(value.read, true))
        end
    end

    return write
end

module.unwrap = function<T>(rawDataWrapper : {[any] : any}) : unwrap<T>
    local unwrapped : any = {}

    for key, dataWrapper in pairs(rawDataWrapper.__PDS_ID and rawDataWrapper.value or rawDataWrapper) do
        if type(dataWrapper.value) == "table" and dataWrapper.__PDS_OPTIONAL_TYPE ~= "any" then
            unwrapped[key] = module.unwrap<<{}>>(dataWrapper)
        else
            unwrapped[key] = dataWrapper.value
        end
    end

    return unwrapped :: unwrap<T>
end

module.destroyDataHandler = function(dataHandler : dataHandler, dontDestroyChildren : boolean?)
    local connection : replica.replicaConnection? = rawget(dataHandler :: any, "_replicaConnection")
    local replicaContext : replicaContext? = rawget(dataHandler :: any, "_replicaContext")
    
    if 
        replicaContext
        and replicaContext.type == "client"
        and connection
    then
        connection:Disconnect()
    end

    rawset(dataHandler :: any, "_replicaContext", nil)

    if dataHandler._onDestroyed then
        dataHandler._onDestroyed()
    end

    if not dontDestroyChildren then
        local _, table_ = module.isTable(dataHandler)
        local tableClass : dataHandler? = rawget(dataHandler :: any, "_tableClass")

        if table_ then
            for key, dataHandler : dataHandler in pairs(table_) do
                module.destroyDataHandler(dataHandler)
            end
        end
        if tableClass then
            module.destroyDataHandler(tableClass, true)
        end
    end
end

module.isTable = function(dataHandler : dataHandler) : (boolean, {[any] : any}?)
    local table_ = rawget(dataHandler :: any, "_table") 
    local tableClass : {[any] : any}? = rawget(dataHandler :: any, "_tableClass") 
    local rawDataWrapper : rawDataWrapper<any>? = rawget(dataHandler :: any, "_rawDataWrapper")

    if table_ or tableClass or rawDataWrapper and rawDataWrapper.__PDS_OPTIONAL_TYPE == "table" then
        return true, table_ or tableClass and tableClass._table
    else 
        return false, nil
    end
end

module.createReplicaContext = function(
    replica : replica.replicaClient | replica.replicaServer,
    leaderboardsReplica : replica.replicaClient | replica.replicaServer,
    player : Player
) : replicaContext
    return if RunService:IsServer()
        then {type = "server", replica = replica, leaderboardsReplica = leaderboardsReplica, player = player}
        else {type = "client", replica = replica, leaderboardsReplica = leaderboardsReplica, player = player}
end

module.solvePath = function(dataHandler : dataHandler, useTableIds : boolean?) : ({any}, replicaContext)
    local path = {}
    local parent = dataHandler

    while parent do
        if rawget(parent :: any, "_replicaContext") then
            if not useTableIds then
                table.insert(path, 1, "value")
                table.insert(path, 1, parent._key)
            else
                local rawDataWrapper : rawDataWrapper<any> = parent._rawDataWrapper
    
                table.insert(path, 1, rawDataWrapper.__PDS_ID)
            end

            parent = rawget(parent :: any, "_parent")
        else
            error("Failed to complete operation on data handler, did you delete this data handler previously?")
        end
    end

    return path, dataHandler._replicaContext :: replicaContext
end

module.getDataHandlerFromPath = function(start : dataHandler, path : {any}) : dataHandler
    local field : any = start

    local function findDataHandlerFromId(dataHandlers : {[any] : dataHandler}, id : string) : dataHandler
        local field : dataHandler

        for _, dataHandler in pairs(dataHandlers) do
            if dataHandler._rawDataWrapper.__PDS_ID == id then
                field = dataHandler

                break
            end
        end

        if field then
            return field
        else
            error(`Could not find table data handler with given id`)
        end
    end
    
    for _, key in ipairs(path) do
        local isTable, table_ = module.isTable(field)

        if isTable then
            if table_ then
                field = table_[key] or findDataHandlerFromId(table_, key)
            else
                error("Data field on path has been set to nil")
            end
        else
            field = field[key] or findDataHandlerFromId(field, key)
        end
    end

    return field
end

return module