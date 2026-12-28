local RunService = game:GetService("RunService")

local replica = require("../Replica")

local module = {}

export type rawDataWrapper<T, U = string?> = {
    value : T,--rawDataWrapper<T>,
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

export type function unwrap(type : type) : type
    local function getUnwrapped(value : type, recursive : boolean?) : type
        local components = value:is("union") and value:components()
        local optionalWrapper = components and components[2]
        local optionalType = optionalWrapper and optionalWrapper:readproperty(types.singleton("__PDS_OPTIONAL_TYPE"))

        value = components and components[1] or value

        if recursive and value:is("table") and (not optionalType or optionalType and optionalType:value() ~= "any") then
            value = unwrap(value)
        end

        return optionalType and types.optional(value) or value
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

module.createReplicaContext = function(
    replica : replica.replicaClient | replica.replicaServer,
    leaderboardsReplica : replica.replicaClient | replica.replicaServer,
    player : Player
) : replicaContext
    return if RunService:IsServer()
        then {type = "server", replica = replica, leaderboardsReplica = leaderboardsReplica, player = player}
        else {type = "client", replica = replica, leaderboardsReplica = leaderboardsReplica, player = player}
end

return module