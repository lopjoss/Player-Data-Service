local RunService = game:GetService("RunService")

local replica = require("../Replica")

local module = {}

export type rawDataWrapper<T, U = string?, V = boolean?> = {
    value : T,--rawDataWrapper<T>,
    __PDS_ID : string,
    __PDS_OPTIONAL_TYPE : U,
    __PDS_IS_COMPOSITE : V,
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
    local function getUnwrapped(type : type, recursive : boolean?) : type
        local isComposite = type:is("table") and type:readproperty(types.singleton("__PDS_IS_COMPOSITE"))

        if not isComposite then
            local components = type:is("union") and type:components()
            local optionalWrapper = components and components[2]
            local optionalType = optionalWrapper and optionalWrapper:readproperty(types.singleton("__PDS_OPTIONAL_TYPE"))

            type = components and components[1] or type

            if recursive and type:is("table") then
                type = unwrap(type)
            end

            return optionalType and types.optional(type) or type
        else
            return type:readproperty(types.singleton("value")) :: type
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

local function deepCopy<T>(value : T) : T
    if type(value) == "buffer" then
        local copy = buffer.create(buffer.len(value))
        
        buffer.copy(copy, 0, value)

        return copy :: T
    elseif type(value) == "table" then
        local copy : {[any] : any} = {}

        for key, child in pairs(value) do
            copy[key] = deepCopy(child)
        end

        return copy :: T
    end

    return value :: T
end

module.deepCopy = deepCopy

module.unwrap = function<T>(rawDataWrapper : rawDataWrapper<{[any] : any}>) : unwrap<T>
    local unwrapped : any = {}

    for key, rawDataWrapper : rawDataWrapper<any> in pairs(rawDataWrapper.__PDS_ID and rawDataWrapper.value or rawDataWrapper) do
        if type(rawDataWrapper.value) == "table" and not rawDataWrapper.__PDS_IS_COMPOSITE then
            unwrapped[key] = module.unwrap<<{}>>(rawDataWrapper)
        else
            unwrapped[key] = deepCopy(rawDataWrapper.value)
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