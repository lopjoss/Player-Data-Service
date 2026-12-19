local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local number = require("@self/fields/number")
local string = require("@self/fields/string")
local table_ = require("@self/fields/table")
local util = require("@self/util")
local generic = require("@self/fields/generic")
local boolean = require("@self/fields/boolean")
local optionalTableWrapper = require("@self/fields/optionalTableWrapper")
local signal = require("./Signal")
local replica = require("./Replica")

type stringClassType = string.classType
type numberClassType = number.classType
type booleanClassType = boolean.classType
type genericCalssType<T> = generic.classType<T>
type optionalTableWrapperClassType<T, U> = optionalTableWrapper.classType<T, U>
type optionalStringClassType = string.optionalClassType
type optionalNumberClassType = number.optionalClassType
type optionalBooleanClassType = boolean.optionalClassType

type rawDataWrapper<T, U = string?> = util.rawDataWrapper<T, U>
type leaderboardWrapper<T> = number.leaderboardWrapper<T>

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
    useOptionalTableWrapperInnerClass : boolean?,
}

type storeDataWrapper<T> = {
    data : T,
    schedulers : {[string] : scheduler},
}

type signalClassType<T, U> = signal.classType<T, U>
type function tableClassType(key : type, value : type, isArray : boolean) : type
    local result = types.newtable()

    local function addMethod(
        name : string,
        parameters : {type},
        returns : {type}
    )
        result:setproperty(types.singleton(name), types.newfunction(
            {head = parameters},
            {head = returns}
        ))
    end

    local transformed = transformPlayerDataField(value)
    local unwrapped = value:is("table") and unwrap(value) or value
    
    addMethod("Get", {result, key}, {transformed})
    addMethod("SetSelf", {result, types.newtable(nil, {index = key, readresult = value, writeresult = value})}, {result})
    addMethod("Iterate", {result}, {types.newfunction({}, {head = {types.optional(key), transformed}})})
    addMethod("OnAdded", {result}, {signalClassType(transformed, key)})
    addMethod("OnRemoved", {result}, {signalClassType(transformed, key)})
    addMethod("GetRawValue", {result}, {types.newtable(nil, {index = key, readresult = unwrapped, writeresult = unwrapped})})

    if isArray then
        addMethod("Insert", {result, value, types.optional(types.number)}, {transformed})
        addMethod("Remove", {result, types.optional(types.number)}, {types.optional(transformed)})
        addMethod("Find", {result, types.unionof(transformed, value), types.optional(types.number)}, {types.optional(types.number)})
    else
        addMethod("Set", {result, key, value}, {transformed})
        addMethod("Delete", {result, key}, {types.optional(transformed)})
    end

    return result
end

type function unwrap(type : type) : type
    local write = types.copy(type)

    local function getUnwrapped(value : type) : type
        if value:is("union") then
            value = value:components()[1]
        end

        if value:is("table") then
            local isOptional = value:readproperty(types.singleton("__PDS_OPTIONAL_TYPE"))
            value = value:readproperty(types.singleton("__PDS_ID"))
                and value:readproperty(types.singleton("value")) :: type
                or value

            if value:is("table") then
                value = unwrap(value)
            end

            return isOptional and types.optional(value) or value
        else
            return value
        end
    end

    local indexer = write:readindexer()

    if indexer then
        write:setindexer(indexer.index, getUnwrapped(indexer.result))
    end

    for key, value in pairs(write:properties()) do
        if value.read then
            write:setproperty(key, getUnwrapped(value.read))
        end
    end

    return write
end

type function transformPlayerDataField(type : type) : type
    if type:is("union") then
        type = type:components()[1]
    end

    if type:is("number") then
        return numberClassType
    elseif type:is("string") then
        return stringClassType
    elseif type:is("boolean") then
        return booleanClassType
    elseif type:is("any") then
        return genericCalssType(types.any)
    elseif type:is("table") then
        local indexer = type:readindexer()
        local optionalType = type:readproperty(types.singleton("__PDS_OPTIONAL_TYPE"))

        if indexer then
            if indexer.index:is("number") then
                return tableClassType(
                    types.number,
                    indexer.result,
                    true
                )
            else
                return tableClassType(
                    indexer.index,
                    indexer.result,
                    false
                )
            end
        elseif optionalType then
            local rawType = type:readproperty(types.singleton("value"))

            if rawType then
                if rawType:is("number") then
                    return optionalNumberClassType
                elseif rawType:is("string") then
                    return optionalStringClassType
                elseif rawType:is("boolean") then
                    return optionalBooleanClassType
                elseif rawType:is("any") then
                    return genericCalssType(types.any)
                elseif rawType:is("table") then
                    return optionalTableWrapperClassType(
                        rawType,
                        transformPlayerDataField(rawType)
                    )
                else
                    error(`Unsupported type {rawType}?`)
                end
            else
                error("No value found in wrapper")
            end
        else
            local self = types.newtable()

            self:setproperty(
                types.singleton("GetRawValue"),
                types.newfunction({head = {self}}, {head = {unwrap(type)}})
            )

            return types.intersectionof(self, transformPlayerDataUDTF(type))
        end
    else
        error(`Unsupported type {type}`)
    end
end

type function transformPlayerDataUDTF(write : type) : type
	assert(write:is("table"), "expected a table type")

    write = types.copy(write)

	for key, value in pairs(write:properties()) do
		if value.read then
			write:setproperty(key, transformPlayerDataField(value.read))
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

        local function getProcessedType(type : type) : type?
            local processedType : type?
            local typeIsNumber = type:is("number")

            if type:is("union") then
                local components = type:components()

                if #components == 2 and components[#components]:is("nil") then
                    local inner = components[1]

                    if inner:is("table") then
                        local indexer = inner:readindexer()

                        if indexer and indexer.result and indexer.result:is("union") then
                            local components = indexer.result:components()

                            if #components == 2 and components[#components]:is("nil") then
                                error("Cannot make the value of an indexed table optional")
                            end
                        end

                        inner = imp(inner, indexedTableOnPath)
                    end

                    typeIsNumber = inner:is("number")
                    processedType = types.unionof(
                        rawDataWrapper(inner, tagOf(inner)),
                        rawDataWrapper(types.singleton(nil), tagOf(inner))
                    )
                else
                    error("Unions are not supported")
                end
            end

            return typeIsNumber and not indexedTableOnPath and types.unionof(
                processedType or type,
                leaderboardWrapper(processedType or type)
            ) or processedType or nil
        end

        local indexer = write:readindexer()

        if indexer then
            indexedTableOnPath = true

            local processedType = getProcessedType(indexer.result)

            if processedType then
                write:setindexer(indexer.index, processedType)
            elseif indexer.result:is("table") then
                write:setindexer(indexer.index, imp(indexer.result, indexedTableOnPath))
            end
        end

        for key, value in pairs(write:properties()) do
            if value.read then
                local processedType = getProcessedType(value.read)

                if processedType then
                    write:setproperty(key, nil)
                    write:setreadproperty(key, processedType)
                elseif value.read:is("table") then
                    write:setproperty(key, imp(value.read, indexedTableOnPath))
                end
            end
        end

        return write
    end

    return imp(write)
end

local module = {}

local function transformPlayerDataField(value : rawDataWrapper<any> | any, key : any, parent : util.dataHandler?, replicaContext : util.replicaContext) : (any, util.rawDataWrapper<any>)
    local rawDataWrapper : util.rawDataWrapper<any> = type(value) == "table" and value.__PDS_ID and value or {
        value = type(value) == "table" and table.clone(value) or value,
        __PDS_ID = HttpService:GenerateGUID(false),
    }

    if rawDataWrapper.__PDS_OPTIONAL_TYPE == "any" then
        return generic.new(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper), rawDataWrapper
    else
        if type(rawDataWrapper.value) == "number" or rawDataWrapper.__PDS_OPTIONAL_TYPE == "number" then
            return rawDataWrapper.__PDS_OPTIONAL_TYPE == "number"
                and number.newOptional(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper)
                or number.new(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper),
                rawDataWrapper
        elseif type(rawDataWrapper.value) == "string" or rawDataWrapper.__PDS_OPTIONAL_TYPE == "string" then
            return rawDataWrapper.__PDS_OPTIONAL_TYPE == "string" 
                and string.newOptional(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper)
                or string.new(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper),
                rawDataWrapper
        elseif type(rawDataWrapper.value) == "boolean" or rawDataWrapper.__PDS_OPTIONAL_TYPE == "boolean" then
            return rawDataWrapper.__PDS_OPTIONAL_TYPE == "boolean"
                and boolean.newOptional(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper)
                or boolean.new(rawDataWrapper.value, replicaContext, key, parent, rawDataWrapper),
                rawDataWrapper
        elseif type(rawDataWrapper.value) == "table" or rawDataWrapper.__PDS_OPTIONAL_TYPE == "table" then
            local tableDataHandler : table_.classType<any, any, any>?
            local wrapperDataHandler : any?
    
            if rawDataWrapper.__PDS_OPTIONAL_TYPE == "table" then
                tableDataHandler = rawDataWrapper.value and table_.new({}, transformPlayerDataField, replicaContext, key, parent, rawDataWrapper)
                wrapperDataHandler = optionalTableWrapper.new(tableDataHandler, transformPlayerDataField :: any, replicaContext, key, parent, rawDataWrapper)
            else
                tableDataHandler = table_.new({}, transformPlayerDataField, replicaContext, key, parent, rawDataWrapper :: util.rawDataWrapper<{[any] : any}>)
            end
    
            if tableDataHandler then
                for key, value in pairs(rawDataWrapper.value) do
                    local dataHandler, rawDataWrapperChild = transformPlayerDataField(value, key, tableDataHandler, replicaContext)
    
                    tableDataHandler._table[key] = dataHandler
                    rawDataWrapper.value[key] = rawDataWrapperChild
                end
            end
    
            return wrapperDataHandler or tableDataHandler, rawDataWrapper
        end
    end

    error(`Unsupported type {type(rawDataWrapper.value)}`)
end

local function transformPlayerData<T>(data : T, replicaContext : util.replicaContext, parent : any?) : transformPlayerDataUDTF<T>
    assert(type(data) == "table", "expected a table type")

    local result = {}

    for key, value in pairs(data) do
        local dataHandler = transformPlayerDataField(value, key, parent, replicaContext)

        result[key] = dataHandler
    end

    return result :: transformPlayerDataUDTF<T>
end

local function deepCopy<T>(data : T) : T
    assert(type(data) == "table", "expected a table type")

    local result : {[any] : any} = {}

    for key, value in pairs(data) do
        if type(value) == "table" then
            result[key] = deepCopy(value)
        else
            result[key] = value
        end
    end

    return result :: T
end

local function reconcile(data : {[any] : any}, template : {[any] : any}, skipIndices : {any}?, dontWrap : boolean?) : {[any] : any}
    for key, value in pairs(template) do
        if not skipIndices or not table.find(skipIndices, key) then
            if not dontWrap then
                local templateWrapper : rawDataWrapper<any>? = type(value) == "table" and value.__PDS_ID and value
                local templateValue = if templateWrapper then templateWrapper.value else value
                local dataWrapper : rawDataWrapper<any> = data[key] or {
                    value = if
                                type(templateValue) == "table"
                                and (not templateWrapper or templateWrapper.__PDS_OPTIONAL_TYPE ~= "any")
                            then {}
                            elseif type(templateValue) == "table"
                            then deepCopy(templateValue)
                            else templateValue,
                    __PDS_ID = HttpService:GenerateGUID(false),
                    __PDS_OPTIONAL_TYPE = templateWrapper and templateWrapper.__PDS_OPTIONAL_TYPE or nil
                }

                if templateWrapper then
                    dataWrapper.__PDS_OPTIONAL_TYPE = templateWrapper.__PDS_OPTIONAL_TYPE
                end

                if type(templateValue) == "table" and type(dataWrapper.value) == "table" and dataWrapper.__PDS_OPTIONAL_TYPE ~= "any" then
                    reconcile(dataWrapper.value :: {[any] : any}, templateValue, nil, dontWrap)
                end

                data[key] = dataWrapper
            else
                if data[key] == nil then
                    data[key] = if type(value) == "table" then {} else value
                end

                if type(value) == "table" then
                    reconcile(data[key], value, nil, dontWrap)
                end
            end
        end
    end

    return data
end

local function wrapPlayerDataFields(data : {[any] : any}, template : {[any] : any}?) : {[any] : util.rawDataWrapper<any>}
    for key, value in pairs(data) do
        local templateValue = template and template[key]
        local templateWrapper : util.rawDataWrapper<any>? = templateValue and type(templateValue) == "table" and templateValue.__PDS_ID and templateValue
        local dataWrapper : util.rawDataWrapper<any>? = type(value) == "table" and value.__PDS_ID and value
        local templateWrapperValue = if templateWrapper then templateWrapper.value else templateValue

        if not dataWrapper then
            dataWrapper = {
                value = value,
                __PDS_ID = HttpService:GenerateGUID(false),
                __PDS_OPTIONAL_TYPE = templateWrapper and templateWrapper.__PDS_OPTIONAL_TYPE or nil,
            }
        else
            dataWrapper = dataWrapper
        end

        data[key] = dataWrapper

        if type(dataWrapper.value) == "table" and dataWrapper.__PDS_OPTIONAL_TYPE ~= "any" then
            wrapPlayerDataFields(dataWrapper.value, templateWrapperValue)
        end
    end

    return data
end

module.optional = function<T>(value : T) : util.rawDataWrapper<T, tagOf<T>>
    return {
        value = value,
        __PDS_ID = HttpService:GenerateGUID(false),
        __PDS_OPTIONAL_TYPE = typeof(value) :: tagOf<T>,
    }
end

module.emptyOptional = function<T>(
    typeName : T & ("number" | "string" | "boolean" | "table" | "any")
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
    }?
) : {
    server : {
        getPlayerDataAsync : (Player) -> transformPlayerDataUDTF<T>?,
        createScheduler : <T>(dataHandler : T, delay : number) -> (T, string),
        destroyScheduler : (schedulerId : string, player : Player?) -> (),
        optional : typeof(module.optional),
        emptyOptional : typeof(module.emptyOptional),
        onLeaderboardsSync : typeof(number.onLeaderboardsSync),
    },
    client : {
        getPlayerDataAsync : () -> transformPlayerDataUDTF<T>,
        optional : typeof(module.optional),
        emptyOptional : typeof(module.emptyOptional),
        onLeaderboardsSync : typeof(number.onLeaderboardsSync),
    },
}
    if RunService:IsServer() then
        local profileStore = require("./ProfileStore")
        local replicaServer = replica.server()

        local wrappedStoreData : storeDataWrapper<T> = {
            data = dataTemplate,
            schedulers = {}
        }
        local playerDataToken = replicaServer.Token("playerData")
        local playerStore = profileStore.New(configs and configs.storeName or "PlayerStore", wrappedStoreData)
        local profiles : {[Player] : profileStore.Profile<storeDataWrapper<T>>} = {}
        local playerData : {[Player] : transformPlayerDataUDTF<T>} = {}
        local pendingRequests : {[Player] : {thread}} = {}
        local replicas : {[Player] : replica.replicaServer} = {}
        local leaderboardsReplica = replicaServer.New({
            data = {},
            Token = replicaServer.Token("leaderboards") :: any,
        })

        number.useMock = configs and configs.useMock or false
        number.processDataTemplate(dataTemplate, leaderboardsReplica)
        task.spawn(number.syncLeaderboards, configs and configs.leaderboardsSyncInterval or 60, leaderboardsReplica)

        local function destroyScheduler(schedulerId : string, player : Player?)
            local function destroy(profile : profileStore.Profile<storeDataWrapper<T>>?)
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
                    local success, dataHandler : any = pcall(util.getDataHandlerFromPath, data, scheduler.path)

                    if success then
                        if scheduler.useOptionalTableWrapperInnerClass then
                            dataHandler = scheduler.useOptionalTableWrapperInnerClass and rawget(dataHandler, "_tableClass")

                            if not dataHandler then
                                destroyScheduler(schedulerId)

                                error("Failed to complete scheduled operation: inner table data handler has been set to nil")
                            end
                        end
                        
                        while #scheduler.ops > 0 do
                            local op = scheduler.ops[1]
                            
                            dataHandler[op.method](dataHandler, table.unpack(op.values))
    
                            table.remove(scheduler.ops, 1)
                        end
                        
                        destroyScheduler(schedulerId, player)
                    else
                        destroyScheduler(schedulerId, player)

                        error(`Failed to complete scheduled operation: {dataHandler}`)
                    end
                end
            end
        end

        local function createScheduler<T>(dataHandler : T, delay : number) : (T, string)
            local path, replicaContext = util.solvePath(dataHandler, true)
            
            if replicaContext.type == "server" then
                local profile = profiles[replicaContext.player]
                
                if profile then
                    if profile:IsActive() then
                        local resolvedDataHandler : any = util.getDataHandlerFromPath(playerData[replicaContext.player], path)
                        local schedulerId = HttpService:GenerateGUID(false)
                        local scheduler : scheduler = {
                            path = path,
                            creationTime = workspace:GetServerTimeNow(),
                            delay = delay,
                            ops = {},
                            useOptionalTableWrapperInnerClass = rawget(resolvedDataHandler :: any, "_tableClass") == dataHandler or nil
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

        local function getPlayerDataAsync(player : Player) : transformPlayerDataUDTF<T>?
            if player.Parent == Players then
                local playerData = playerData[player]

                if playerData then
                    return playerData
                else
                    pendingRequests[player] = pendingRequests[player] or {}

                    table.insert(pendingRequests[player], coroutine.running())

                    return coroutine.yield<<(), (transformPlayerDataUDTF<T>?)>>()
                end
            else
                return nil
            end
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
                    
                    wrapPlayerDataFields(profile.Data.data, wrappedStoreData.data)

                    if not configs or not configs.dontReconcile then
                        reconcile(profile.Data :: any, wrappedStoreData :: any, {"data"}, true)
                        reconcile(profile.Data.data, wrappedStoreData.data)
                    end

                    profile.OnSessionEnd:Connect(function()
                        playerData[player] = nil
                        profiles[player] = nil

                        leaderboardsReplica:Unsubscribe(player)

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
    
                            data = transformPlayerData(profile.Data.data, util.createReplicaContext(replica, leaderboardsReplica, player))
    
                            playerData[player] = data
                            replicas[player] = replica
    
                            for schedulerId, scheduler in pairs(profile.Data.schedulers) do
                                local delay = scheduler.creationTime + scheduler.delay - workspace:GetServerTimeNow()
    
                                task.delay(delay, function()
                                    processSchedulerOps(player, schedulerId)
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
                emptyOptional = module.emptyOptional,
                onLeaderboardsSync = number.onLeaderboardsSync,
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

            number.initClientLeaderboardsSyncListener(replica)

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
                emptyOptional = module.emptyOptional,
                onLeaderboardsSync = number.onLeaderboardsSync,
            },
        }
    end
end

return module
