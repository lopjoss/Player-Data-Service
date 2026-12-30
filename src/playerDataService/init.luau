local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")

local util = require("@self/util")
local replica = require("./Replica")
local handler = require("@self/handler")

type numberClassType<T = number> = handler.numberClassType<T>
type booleanClassType<T = boolean> = handler.booleanClassType<T>
type genericClassType<T> = handler.genericClassType<T>
type optionalTableWrapperClassType<T, U> = handler.optionalTableWrapperClassType<T, U>
type tableClassType<T, U, V> = handler.tableClassType<T, U, V>

type rawDataWrapper<T, U = string?, V = boolean?> = util.rawDataWrapper<T, U, V>
type leaderboardWrapper<T> = handler.leaderboardWrapper<T>

type schedulerOp = {
    method : string,
    values : {any},
    id : string,
    schedulerId : string,
}

type scheduler = {
    path : {any},
    creationTime : number,
    delay : number,
    ops : {schedulerOp},
}

type playerDataWrapper<T> = {
    data : T,
    schedulers : {[string] : scheduler},
    failedLDDeletions : {string},
}

type unwrap<T> = util.unwrap<T>

type function transformPlayerDataFieldUDTF(type : type) : type
    local isComposite = type:is("table") and type:readproperty(types.singleton("__PDS_IS_COMPOSITE"))

    if not isComposite then
        local components = type:is("union") and type:components()
        local optionalWrapper = components and components[2]
        local optionalType = optionalWrapper and optionalWrapper:readproperty(types.singleton("__PDS_OPTIONAL_TYPE"))

        type = components and components[1] or type 

        if type:is("number") or optionalType and optionalType:value() == "number" then
            return numberClassType(optionalType and types.optional(types.number) or types.number)
        elseif type:is("string") or optionalType and optionalType:value() == "string" then
            return genericClassType(optionalType and types.optional(types.string) or types.string)
        elseif type:is("boolean") or optionalType and optionalType:value() == "boolean" then
            return booleanClassType(optionalType and types.optional(types.boolean) or types.boolean)
        elseif type:is("buffer") or optionalType and optionalType:value() == "buffer" then
            return genericClassType(optionalType and types.optional(types.buffer) or types.buffer)
        elseif type:is("table") then
            local indexer = type:readindexer()

            if optionalType then
                return optionalTableWrapperClassType(
                    type,
                    transformPlayerDataFieldUDTF(type)
                )
            elseif indexer then
                return tableClassType(
                    indexer.index,
                    transformPlayerDataFieldUDTF(indexer.result),
                    indexer.result
                )
            else
                local result = types.newtable()

                result:setproperty(
                    types.singleton("GetRawTable"),
                    types.newfunction({head = {result}}, {head = {unwrap(type)}})
                )

                return types.intersectionof(result, transformPlayerDataUDTF(type))
            end
        else
            error(`Unsupported type {type}`)
        end
    else
        return genericClassType(type:readproperty(types.singleton("value")))
    end
end

type function transformPlayerDataUDTF(write : type) : type
	assert(write:is("table"), "expected a table type")

    write = types.copy(write)

	for key, value in pairs(write:properties()) do
		if value.read then
			write:setproperty(key, transformPlayerDataFieldUDTF(value.read))
		end
	end

    return write
end

type function tagOf(type : type) : type
    return types.singleton(type.tag)
end

export type function processSchema(write : type) : type
	local function imp(write : type, indexedTableOnPath : boolean?) : type
        assert(write:is("table"), "expected a table type")

        local function getProcessedType(type : type) : type
            local typeIsNumber = type:is("number")
            local isUnion = type:is("union")

            if isUnion or type:is("intersection") then
                local components = type:components()

                if 
                    isUnion and #components == 2
                    and components[2]:is("nil")
                    and not components[1]:is("union")
                    and not components[1]:is("intersection")
                then
                    local inner = components[1]

                    if inner:is("table") then
                        inner = imp(inner, indexedTableOnPath)
                    end

                    typeIsNumber = inner:is("number")
                    type = types.unionof(
                        inner,
                        rawDataWrapper(types.singleton(nil), tagOf(inner))
                    )
                else
                    local compositeWrapper : type = types.copy(
                        rawDataWrapper(type, types.optional(types.string), types.singleton(true))
                    )
                    compositeWrapper:setwriteproperty(types.singleton("value"), nil)

                    return compositeWrapper
                end
            end

            return typeIsNumber and not indexedTableOnPath and types.unionof(type, leaderboardWrapper(type)) or type
        end

        local indexer = write:readindexer()

        if indexer then
            indexedTableOnPath = true

            local processedType = getProcessedType(indexer.result)

            write:setindexer(indexer.index, processedType)

            if indexer.result:is("table") then
                write:setindexer(indexer.index, imp(indexer.result, indexedTableOnPath))
            end
        end

        for key, value in pairs(write:properties()) do
            if value.read then
                local processedType = getProcessedType(value.read)

                write:setproperty(key, nil)
                write:setreadproperty(key, processedType)

                if value.read:is("table") then
                    write:setproperty(key, imp(value.read, indexedTableOnPath))
                end
            end
        end

        if write:is("union") or write:is("intersection") then
            write = getProcessedType(write)
        end

        return write
    end

    return imp(write)
end

local module = {}

local function transformPlayerDataField(
    value : rawDataWrapper<any> | any,
    key : any,
    replicaContext : util.replicaContext,
    playerDataWrapper : playerDataWrapper<any>?,
    parent : handler.classType?,
    fromReplica : boolean?,
    fromLoad : boolean?
) : (handler.classType, util.rawDataWrapper<any>)
    local rawDataWrapper : util.rawDataWrapper<any> = 
        if type(value) == "table" and value.__PDS_ID then
            not fromReplica and table.clone(value) or value
        else
            {
                value = type(value) == "table" and table.clone(value) or value,
                __PDS_ID = HttpService:GenerateGUID(false),
            }
    local isTable = typeof(rawDataWrapper.value) == "table" and not rawDataWrapper.__PDS_IS_COMPOSITE

    if not fromReplica then
        if not fromLoad then
            rawDataWrapper.__PDS_ID = HttpService:GenerateGUID(false)
        end

        if rawDataWrapper.__PDS_IS_COMPOSITE or type(rawDataWrapper.value) == "buffer" then
            rawDataWrapper.value = util.deepCopy(rawDataWrapper.value)
        end
    end

    local fieldHandler = handler.new(
        isTable and {} or rawDataWrapper.value,
        replicaContext,
        key,
        parent,
        rawDataWrapper,
        function(value : any, key : any, parent : any, fromReplica : boolean?)
            return transformPlayerDataField(value, key, replicaContext, playerDataWrapper, parent, fromReplica)
        end,
        playerDataWrapper and playerDataWrapper.failedLDDeletions
    )

    if isTable then
        for key, value in pairs(rawDataWrapper.value) do
            local handler, rawDataWrapperChild = transformPlayerDataField(value, key, replicaContext, playerDataWrapper, fieldHandler, fromReplica, fromLoad)

            fieldHandler._value[key] = handler
            rawDataWrapper.value[key] = rawDataWrapperChild
        end
    end

    return fieldHandler, rawDataWrapper
end

local function transformPlayerData<T>(data : T, replicaContext : util.replicaContext, playerDataWrapper : playerDataWrapper<any>?) : transformPlayerDataUDTF<T>
    assert(type(data) == "table", "expected a table type")

    local result = {}

    for key, value in pairs(data) do
        result[key], data[key] = transformPlayerDataField(value, key, replicaContext, playerDataWrapper, nil, false, true)
    end

    return result :: transformPlayerDataUDTF<T>
end

local function reconcilePlayerData(data : {[any] : any}, template : {[any] : any}, write : boolean) : {[any] : any}
    for key, value in pairs(template) do
        local templateWrapper : rawDataWrapper<any>? = type(value) == "table" and value.__PDS_ID and value
        local templateValue = if templateWrapper then templateWrapper.value else value
        local dataWrapper : rawDataWrapper<any>? = data[key] or if write then {
            value = if type(templateValue) == "table" and not templateWrapper
                then {}
                else templateValue, 
            __PDS_ID = HttpService:GenerateGUID(false),
            __PDS_OPTIONAL_TYPE = templateWrapper and templateWrapper.__PDS_OPTIONAL_TYPE or nil,
            __PDS_IS_COMPOSITE = templateWrapper and templateWrapper.__PDS_IS_COMPOSITE or nil,
        } else nil

        if dataWrapper and templateWrapper then
            dataWrapper.__PDS_OPTIONAL_TYPE = templateWrapper.__PDS_OPTIONAL_TYPE
            dataWrapper.__PDS_IS_COMPOSITE = templateWrapper.__PDS_IS_COMPOSITE
        end

        if 
            dataWrapper and not dataWrapper.__PDS_IS_COMPOSITE
            and type(templateValue) == "table" and type(dataWrapper.value) == "table"
        then
            reconcilePlayerData(dataWrapper.value :: {[any] : any}, templateValue, write)
        end

        data[key] = dataWrapper
    end

    return data
end

local function reconcilePlayerDataWrapper(data : {[any] : any}, template : {[any] : any}) : {[any] : any}
    for key, value in pairs(template) do
        if key ~= "data" then
            if data[key] == nil then
                data[key] = if type(value) == "table" then {} else value
            end

            if type(value) == "table" then
                reconcilePlayerDataWrapper(data[key], value)
            end
        end
    end

    return data
end

local function wrapPlayerData(data : {[any] : any}, template : {[any] : any}?) : {[any] : util.rawDataWrapper<any>}
    for key, value in pairs(data) do
        local templateValue = template and template[key]
        local templateWrapper : util.rawDataWrapper<any>? = templateValue and type(templateValue) == "table" and templateValue.__PDS_ID and templateValue
        local dataWrapper : util.rawDataWrapper<any>? = type(value) == "table" and value.__PDS_ID and value
        local templateWrapperValue = if templateWrapper then templateWrapper.value else templateValue

        if not dataWrapper then
            local newWrapper : util.rawDataWrapper<any> = {
                value = value,
                __PDS_ID = HttpService:GenerateGUID(false),
            }

            dataWrapper = newWrapper
        else
            dataWrapper = dataWrapper
        end

        data[key] = dataWrapper

        if type(dataWrapper.value) == "table" then
            if not dataWrapper.__PDS_IS_COMPOSITE and (not templateWrapper or not templateWrapper.__PDS_IS_COMPOSITE) then
                wrapPlayerData(dataWrapper.value, templateWrapperValue)
            elseif not dataWrapper.__PDS_IS_COMPOSITE and templateWrapper and templateWrapper.__PDS_IS_COMPOSITE then
                wrapPlayerData(dataWrapper.value)
    
                dataWrapper.value = util.unwrap<<{}>>(dataWrapper.value)
            end
        end
    end

    return data
end

local function getDataHandlerFromPath(start : handler.classType, path : {any}) : handler.classType
    local field = start

    local function findDataHandlerFromId(handlers : {[any] : handler.classType}, id : string) : handler.classType
        local field : handler.classType

        for _, handler in pairs(handlers) do
            if handler._rawDataWrapper.__PDS_ID == id then
                field = handler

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
        local table_ : {[any] : handler.classType}? = field :: any
        
        if field._rawDataWrapper then
            local _, handlerTable = field:_IsTable()

            table_ = handlerTable
        end

        if table_ then
            field = table_[key] or findDataHandlerFromId(table_, key)
        else
            error("Data field on path has been set to nil")
        end
    end

    return field
end

module.composite = function<T>(rawDataValue : T) : util.rawDataWrapper<T, string?, true>
    return {
        value = rawDataValue,
        __PDS_ID = HttpService:GenerateGUID(false),
        __PDS_IS_COMPOSITE = true,
    }
end

module.optional = function<T>(
    typeName : T & ("number" | "string" | "boolean" | "table" | "buffer")
) : util.rawDataWrapper<nil, T>
    return {
        value = nil,
        __PDS_ID = HttpService:GenerateGUID(false),
        __PDS_OPTIONAL_TYPE = typeName,
    }
end

module.leaderboard = function<T>(value : T, storeName : string) : leaderboardWrapper<T>
    return {
        value = value,
        __PDS_ODS_NAME = storeName,
    }
end

module.init = function<T>(
    dataTemplate : T,
    configs : {
        storeName : string?,
        useMock : boolean?,
        dontReconcile : boolean?,
        leaderboardsSyncInterval : number?,
        maxLeaderboardEntries : number?,
    }?
) : {
    server : {
        getPlayerDataAsync : (player : Player) -> transformPlayerDataUDTF<T>,
        createScheduler : <T>(handler : T & handler.classType, delay : number) -> (T, string),
        destroyScheduler : (schedulerId : string, player : Player?) -> (),
        optional : typeof(module.optional),
        onLeaderboardsSync : typeof(handler.onLeaderboardsSync),
        getOfflineDataAsync : (userId : number) -> unwrap<T>,
        composite : typeof(module.composite),
    },
    client : {
        getPlayerDataAsync : () -> transformPlayerDataUDTF<T>,
        optional : typeof(module.optional),
        onLeaderboardsSync : typeof(handler.onLeaderboardsSync),
        composite : typeof(module.composite),
    },
}
    if RunService:IsServer() then
        local profileStore = require("./ProfileStore")
        local replicaServer = replica.server()

        local defaultPlayerData : playerDataWrapper<T> = {
            data = dataTemplate,
            schedulers = {},
            failedLDDeletions = {}
        }
        local playerDataToken = replicaServer.Token("playerData")
        local playerStore = profileStore.New(configs and configs.storeName or "PlayerStore", defaultPlayerData)
        local profiles : {[Player] : profileStore.Profile<playerDataWrapper<T>>} = {}
        local playerData : {[Player] : transformPlayerDataUDTF<T>} = {}
        local pendingRequests : {[Player] : {thread}} = {}
        local replicas : {[Player] : replica.replicaServer} = {}
        local leaderboardsReplica = replicaServer.New({
            data = {},
            Token = replicaServer.Token("leaderboards") :: any,
        })

        handler.useMock = configs and configs.useMock or false
        handler.initLeaderboards(dataTemplate, leaderboardsReplica)
        task.spawn(
            handler.syncLeaderboards,
            configs and configs.leaderboardsSyncInterval or 60,
            configs and configs.maxLeaderboardEntries or 100,
            leaderboardsReplica
        )

        local function destroyScheduler(schedulerId : string, player : Player?)
            local function destroy(profile : profileStore.Profile<playerDataWrapper<T>>?)
                if profile then
                    if profile:IsActive() then
                        profile.Data.schedulers[schedulerId] = nil
                    else
                        error("Profile is inactive")
                    end
                else
                    error("No profile found")
                end
            end

            if not player then
                for _, profile in pairs(profiles) do
                    if profile.Data.schedulers[schedulerId] then
                        destroy(profile)

                        return
                    end
                end

                error("No profile found")
            else
                destroy(profiles[player])
            end
        end

        local function processSchedulerOps(player : Player, schedulerId : string)
            local profile = profiles[player]
            local data = playerData[player]

            if data and profile and profile:IsActive() then
                local scheduler = profile.Data.schedulers[schedulerId]

                if scheduler then
                    local success, handler : handler.classType = pcall(getDataHandlerFromPath, data, scheduler.path)

                    if success then
                        while #scheduler.ops > 0 do
                            local op = scheduler.ops[1]
                            
                            ;(handler :: any)[op.method](handler, table.unpack(op.values))
    
                            table.remove(scheduler.ops, 1)
                        end
                        
                        destroyScheduler(schedulerId, player)
                    else
                        destroyScheduler(schedulerId, player)

                        error(`Failed to complete scheduled operation: {handler}`)
                    end
                end
            end
        end

        local function createScheduler<T>(handler : T & handler.classType, delay : number) : (T, string)
            local path, replicaContext = handler:_SolvePath(true)
            
            if replicaContext.type == "server" then
                local profile = profiles[replicaContext.player]
                
                if profile then
                    if profile:IsActive() then
                        local schedulerId = HttpService:GenerateGUID(false)
                        local scheduler : scheduler = {
                            path = path,
                            creationTime = workspace:GetServerTimeNow(),
                            delay = delay,
                            ops = {},
                        }

                        profile.Data.schedulers[schedulerId] = scheduler

                        task.delay(delay, function()
                            processSchedulerOps(replicaContext.player, schedulerId)
                        end)

                        return setmetatable({}, {
                            __index = function(_, methodName : string)
                                return function(_, ...)
                                    if profile:IsActive() then
                                        local scheduler = profile.Data.schedulers[schedulerId]

                                        if scheduler then
                                            local op : schedulerOp = {
                                                method = methodName,
                                                values = table.pack(...),
                                                id = HttpService:GenerateGUID(),
                                                schedulerId = schedulerId,
                                            }

                                            table.insert(scheduler.ops, op)
                                        else
                                            error("Scheduler has been destroyed")
                                        end
                                    else
                                        error("Profile is inactive")
                                    end
                                end
                            end,
                        }) :: T, schedulerId
                    else
                        error("Profile is inactive")
                    end
                else
                    error("No profile found")
                end
            else
                error("ReplicaContext is not set to server")
            end
        end

        local function getPlayerDataAsync(player : Player) : transformPlayerDataUDTF<T>
            if player.Parent == Players then
                local playerData = playerData[player]

                if playerData then
                    return playerData
                else
                    pendingRequests[player] = pendingRequests[player] or {}

                    table.insert(pendingRequests[player], coroutine.running())

                    playerData = coroutine.yield<<(), (transformPlayerDataUDTF<T>?)>>()

                    if playerData then
                        return playerData
                    end
                end
            end

            error("Player left before being able to retreive its data")
        end

        local function clearPendingRequests(player : Player, playerData : transformPlayerDataUDTF<T>?)
            local playerPendingRequests = pendingRequests[player]

            if playerPendingRequests then
                pendingRequests[player] = nil
                
                for _, thread in ipairs(playerPendingRequests) do
                    task.spawn(thread, player.Parent == Players and playerData or nil)
                end
            end
        end

        local function initPlayer(player : Player)
            if replicaServer then
                local profile = (configs and configs.useMock and playerStore.Mock or playerStore):StartSessionAsync(`{player.UserId}`, {
                    Cancel = function()
                        return player.Parent ~= Players
                    end,
                })
                local data : transformPlayerDataUDTF<T>?

                if profile ~= nil then
                    local thread : thread?

                    print("Loaded profile:", profile)

                    profile:AddUserId(player.UserId)
                    
                    wrapPlayerData(profile.Data.data, defaultPlayerData.data)
                    reconcilePlayerDataWrapper(profile.Data :: any, defaultPlayerData :: any)
                    reconcilePlayerData(profile.Data.data, defaultPlayerData.data, not (configs and configs.dontReconcile))

                    profile.OnSessionEnd:Connect(function()
                        playerData[player] = nil
                        profiles[player] = nil

                        leaderboardsReplica:Unsubscribe(player)

                        handler.cleanUpPlayerLeaderboardWrites(player)

                        if thread then
                            task.spawn(thread)
                        end

                        if replicas[player] then
                            replicas[player]:Destroy()
                            replicas[player] = nil
                        end

                        player:Kick(`profile session has ended, please rejoin`)
                    end)

                    profiles[player] = profile

                    if player.Parent == Players then
                        if not replicaServer.ReadyPlayers[player] then
                            thread = coroutine.running()

                            local conn : replica.replicaConnection
                            conn = replicaServer.NewReadyPlayer:Connect(function(readyPlayer)
                                if readyPlayer == player then
                                    conn:Disconnect()

                                    task.spawn(thread :: thread)
                                end
                            end)

                            coroutine.yield()

                            conn:Disconnect()

                            thread = nil
                        end

                        if replicaServer.ReadyPlayers[player] then
                            local replica = replicaServer.New({
                                Token = playerDataToken :: any,
                                Data = profile.Data.data,
                            })

                            replica:Subscribe(player)
                            leaderboardsReplica:Subscribe(player)
    
                            handler.initPlayerLeaderboardWrites(player, leaderboardsReplica)

                            data = transformPlayerData(profile.Data.data, util.createReplicaContext(replica, leaderboardsReplica, player), profile.Data)
    
                            playerData[player] = data
                            replicas[player] = replica
    
                            for schedulerId, scheduler in pairs(profile.Data.schedulers) do
                                local delay = scheduler.creationTime + scheduler.delay - workspace:GetServerTimeNow()
    
                                task.delay(delay, function()
                                    processSchedulerOps(player, schedulerId)
                                end)
                            end

                            for _, storeName in ipairs(profile.Data.failedLDDeletions) do
                                task.spawn(function()
                                    local dataStore = DataStoreService:GetOrderedDataStore(storeName)
                                    local success = handler.writeLeaderboard(player, dataStore, storeName)
    
                                    if success then
                                        local index = table.find(profile.Data.failedLDDeletions, storeName)

                                        if index then
                                            table.remove(profile.Data.failedLDDeletions, index)
                                        end
                                    end
                                end)
                            end
                        end
                    else
                        profile:EndSession()
                    end
                else
                    player:Kick("profile failed to load, please rejoin")
                end

                clearPendingRequests(player, data)
            end
        end

        local function getOfflineDataAsync(userId : number) : unwrap<T>
            local player = Players:GetPlayerByUserId(userId)
            local profile : profileStore.Profile<playerDataWrapper<T>>? = player and profiles[player]

            if not profile then
                local success, profile = pcall<<(), (profileStore.Profile<playerDataWrapper<T>>)>>(function()
                    return (configs and configs.useMock and playerStore.Mock or playerStore):GetAsync(`{userId}`) :: profileStore.Profile<playerDataWrapper<T>>
                end)
    
                if success and profile then
                    return util.unwrap(profile.Data.data)
                else
                    error(`Failed to get offline data from user ID {userId}: {profile or "No player found with given ID"}`)
                end
            else
                return util.unwrap(profile.Data.data)
            end
        end

        Players.PlayerAdded:Connect(function(player)
            initPlayer(player)
        end)

        Players.PlayerRemoving:Connect(function(player)
            local profile = profiles[player]

            if profile ~= nil then
                profile:EndSession()
            end
        end)

        for _, player in ipairs(Players:GetPlayers()) do
            task.spawn(initPlayer, player)
        end

        return {
            server = {
                getPlayerDataAsync = getPlayerDataAsync,
                createScheduler = createScheduler,
                destroyScheduler = destroyScheduler,
                optional = module.optional,
                onLeaderboardsSync = handler.onLeaderboardsSync,
                getOfflineDataAsync = getOfflineDataAsync,
                composite = module.composite,
            },
            client = nil :: any,
        }
    else
        local function processDataTemplate(data : {[any] : any})
            for key, value in pairs(data) do
                local leaderboardWrapper : leaderboardWrapper<any>? = type(value) == "table" and value.__PDS_ODS_NAME and value
                value = leaderboardWrapper and leaderboardWrapper.value or value

                if leaderboardWrapper then
                    data[key] = leaderboardWrapper.value
                end

                if type(value) == "table" then
                    processDataTemplate(value)
                end
            end
        end

        processDataTemplate(dataTemplate)

        local replicaClient = replica.client()
        local playerData : transformPlayerDataUDTF<T>?
        local leaderboardsReplica : replica.replicaClient?
        local waitingOnPlayerData : {thread} = {}
        local waitingOnLeaderboardsReplica : {thread} = {}

        replicaClient.RequestData()

        replicaClient.OnNew("playerData", function(replica)
            if not leaderboardsReplica then
                table.insert(waitingOnLeaderboardsReplica, coroutine.running())

                leaderboardsReplica = coroutine.yield<<(), (replica.replicaClient)>>()
            end

            playerData = transformPlayerData(replica.Data :: T, util.createReplicaContext(replica, leaderboardsReplica :: replica.replicaClient, Players.LocalPlayer))

            for _, v in ipairs(waitingOnPlayerData) do
                task.spawn(v, playerData)
            end
        end)
        replicaClient.OnNew("leaderboards", function(replica)
            leaderboardsReplica = replica

            handler.initClientLeaderboardsSyncListener(replica)

            for _, v in ipairs(waitingOnLeaderboardsReplica) do
                task.spawn(v, replica)
            end
        end)

        local function getPlayerDataAsync() : transformPlayerDataUDTF<T>
            if playerData then
                return playerData
            else
                table.insert(waitingOnPlayerData, coroutine.running())

                return coroutine.yield<<(), (transformPlayerDataUDTF<T>)>>()
            end
        end

        return {
            server = nil :: any,
            client = {
                getPlayerDataAsync = getPlayerDataAsync,
                optional = module.optional,
                onLeaderboardsSync = handler.onLeaderboardsSync,
                composite = module.composite,
            },
        }
    end
end

return module
