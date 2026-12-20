local signal = require("../../Signal")
local util = require("../util")
local replica = require("../../Replica")

type signalClassType<T, U> = signal.classType<T, U>
type unwrap<T> = util.unwrap<T>

export type function publicClassType(key : type, value : type, transformed : type) : type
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

    local unwrapped = value:is("table") and unwrap(value) or value
    local signal = signalClassType(transformed, key)
    
    addMethod("Get", {result, key}, {transformed})
    addMethod("SetSelf", {result, types.newtable(nil, {index = key, readresult = value, writeresult = value})}, {result})
    addMethod("Iterate", {result}, {types.newfunction({}, {head = {types.optional(key), transformed}})})
    addMethod("OnAdded", {result}, {signal})
    addMethod("OnRemoved", {result}, {signal})
    addMethod("GetRawValue", {result}, {types.newtable(nil, {index = key, readresult = unwrapped, writeresult = unwrapped})})

    if key:is("number") then
        addMethod("Insert", {result, value, types.optional(types.number)}, {transformed})
        addMethod("Remove", {result, types.optional(types.number)}, {types.optional(transformed)})
        addMethod("Find", {result, types.unionof(transformed, value), types.optional(types.number)}, {types.optional(types.number)})
    else
        addMethod("Set", {result, key, value}, {transformed})
        addMethod("Delete", {result, key}, {types.optional(transformed)})
    end

    return result
end

type transformPlayerDataField<T, U, V> = (value : V, key : T, parent : classType<T, U, V>) -> (U, util.rawDataWrapper<{[T] : V}>)
type classContent<T, U, V> = {
    _table : {[T] : U},
    _onAddedSignal : signal.classType<U, T>?,
    _onRemovedSignal : signal.classType<U, T>?,
    _transformPlayerDataField : transformPlayerDataField<T, U, V>,
    _replicaContext : util.replicaContext?,
    _replicaConnection : replica.replicaConnection?,
    _parent : util.dataHandler?,
    _key : any,
    _rawDataWrapper : util.rawDataWrapper<{[T] : util.rawDataWrapper<V>}>,
    _onPathChanged : (() -> ())?,
    _onDestroyed : (() -> ())?,
}
type classMethods<T, U, V> = {
    Get : (self : classType<T, U, V>, key : T) -> U,
    OnAdded : (self : classType<T, U, V>) -> signal.classType<U, T>,
    OnRemoved : (self : classType<T, U, V>) -> signal.classType<U, T>,
    Iterate : (self : classType<T, U, V>) -> () -> (T?, U),
    SetSelf : (self : classType<T, U, V>, value : {[T] : V}) -> classType<T, U, V>,
    GetRawValue : (self : classType<T, U, V>) -> {[T] : V},

    -- dictionary
    Set : (self : classType<T, U, V>, key : T, value : V) -> U,
    Delete : (self : classType<T, U, V>, key : T) -> U?,

    -- array
    _UpdateKeys : (self : classType<T, U, V>) -> (),
    Insert : (self : classType<T, U, V>, value : V, position : number?) -> U,
    Remove : (self : classType<T, U, V>, position : number?) -> U?,
    Find : (self : classType<T, U, V>, needle : U | V, init : number?) -> number?
}
export type classType<T, U, V> = classContent<T, U, V> & classMethods<T, U, V>

local module = {}
local methods = {} :: classMethods<unknown, unknown, unknown>
module.__index = function<T, U, V>(self : classContent<T, U, V>, key : any) : any
    local method = (methods :: any)[key]

    if method ~= nil then
        return method
    end

    return self._table[key]
end

module.new = function<T, U, V>(
    table : {[T] : U},
    transformPlayerDataField : transformPlayerDataField<T, U, V>,
    replicaContext : util.replicaContext,
    key : any,
    parent : util.dataHandler?,
    rawDataWrapper : util.rawDataWrapper<{[T] : V}>
) : classType<T, U, V>
    local classContent : classContent<T, U, V> = {
        _table = table,
        _transformPlayerDataField = transformPlayerDataField,
        _replicaContext = replicaContext,
        _key = key,
        _parent = parent,
        _rawDataWrapper = rawDataWrapper,
    }
    local self = setmetatable(classContent, module) :: classType<T, U, V>

    classContent._onDestroyed = function()
        if self._onAddedSignal then
            self._onAddedSignal:Destroy()
        end

        if self._onRemovedSignal then
            self._onRemovedSignal:Destroy()
        end
    end

    if replicaContext.type == "client" then
        local function onPathChanged()
            local replicaConnection : index<classContent<T, U, V>, "_replicaConnection"> = rawget(self :: any, "_replicaConnection")
            
            if replicaConnection then
                replicaConnection:Disconnect()
            end

            self._replicaConnection = replicaContext.replica:OnChange(function(action, onChangedPath, value, key, isTableSetOp : boolean?)
                if action == "Set" and isTableSetOp or action == "TableInsert" or action == "TableRemove" then
                    local path = util.solvePath(self)
                
                    if #path + 1 == #onChangedPath or #path == #onChangedPath then
                        for i, key in ipairs(path) do
                            if key ~= onChangedPath[i] then
                                return
                            end
                        end

                        if action == "TableInsert" then
                            self:Insert(value, key)
                        elseif action == "TableRemove" then
                            self:Remove(key)
                        elseif action == "Set" then
                            if #path + 1 == #onChangedPath then
                                key = onChangedPath[#onChangedPath]

                                if value ~= nil then
                                    self:Set(key, value)
                                else
                                    self:Delete(key)
                                end
                            else
                                self:SetSelf(value)
                            end
                        end
                    end
                end
            end)
        end

        onPathChanged()

        self._onPathChanged = onPathChanged
    end

    return self
end

methods.OnAdded = function<T, U, V>(self : classType<T, U, V>) : signal.classType<U, T>
    local onAddedSignal : signal.classType<U, T>? = rawget(self :: any, "_onAddedSignal")

    if onAddedSignal then
        return onAddedSignal
    else
        local signal = signal.new()

        self._onAddedSignal = signal

        return signal
    end
end

methods.OnRemoved = function<T, U, V>(self : classType<T, U, V>) : signal.classType<U, T>
    local onRemovedSignal : signal.classType<U, T>? = rawget(self :: any, "_onRemovedSignal")
    
    if onRemovedSignal then
        return onRemovedSignal
    else
        local signal = signal.new()

        self._onRemovedSignal = signal

        return signal
    end
end

methods.Iterate = function<T, U, V>(self : classType<T, U, V>) : () -> (T?, U)
    local key : T? = nil

    return function()
        local value : U
        key, value = next(self._table, key)

        return key, value
    end
end

methods.SetSelf = function<T, U, V>(self : classType<T, U, V>, value : {[T] : V}?) : classType<T, U, V>
    local replicaContext : util.replicaContext? = rawget(self :: any, "_replicaContext")

    if replicaContext then
        if value then
            local onRemovedSignal : signal.classType<U, T>? = rawget(self :: any, "_onRemovedSignal")
            local onAddedSignal : signal.classType<U, T>? = rawget(self :: any, "_onAddedSignal")
            local removed : {[T] : U} = {}

            if self._table then
                for key, dataHandler in pairs(self._table) do
                    util.destroyDataHandler(dataHandler)
    
                    removed[key] = dataHandler
                end
            end

            local path = util.solvePath(self)
            local dataHandlers : {[T] : U} = {}
            local rawData : {[T] : util.rawDataWrapper<V>} = {}

            for key, value in pairs(value) do
                local dataHandler, rawDataWrapper = self._transformPlayerDataField(value, key, self)
    
                dataHandlers[key] = dataHandler
                rawData[key] = rawDataWrapper
            end

            self._table = dataHandlers

            if replicaContext.type == "server" then
                replicaContext.replica:Set(path, rawData, true)
            end

            if onRemovedSignal then
                for key, dataHandler in pairs(removed) do
                    onRemovedSignal:Fire(dataHandler, key)
                end
            end
                
            if onAddedSignal then
                for key, dataHandler in pairs(dataHandlers) do
                    onAddedSignal:Fire(dataHandler, key)
                end
            end
        end
    end

    return self
end

methods.Get = function<T, U, V>(self : classType<T, U, V>, key : T) : U
    return self._table[key]
end

methods.GetRawValue = function<T, U, V>(self : classType<T, U, V>) : {[T] : V}
    local function unwrap(rawDataWrapper : util.rawDataWrapper<{[any] : any}>) : {[any] : any}
        local unwrapped : {[any] : any} = {}

        for key, dataWrapper : util.rawDataWrapper<any> in pairs(rawDataWrapper.value) do
            if type(dataWrapper.value) == "table" and dataWrapper.__PDS_OPTIONAL_TYPE ~= "any" then
                unwrapped[key] = unwrap(dataWrapper)
            else
                unwrapped[key] = dataWrapper.value
            end
        end

        return unwrapped
    end

    return unwrap(self._rawDataWrapper)
end

-- dictionary methods

methods.Set = function<T, U, V>(self : classType<T, U, V>, key : T, value : V) : U
    local previousValue = self._table[key]
    
    if previousValue ~= nil then
        util.destroyDataHandler(previousValue)
    end
    
    local path, replicaContext = util.solvePath(self)
    local dataHandler, rawDataWrapper = self._transformPlayerDataField(value, key, self)
    local onAddedSignal : signal.classType<U, T>? = rawget(self :: any, "_onAddedSignal")

    self._table[key] = dataHandler

    if replicaContext.type == "server" then
        table.insert(path, key)

        replicaContext.replica:Set(path, rawDataWrapper, true)
    end

    if previousValue ~= nil then
        local onRemovedSignal : signal.classType<U, T>? = rawget(self :: any, "_onRemovedSignal")
        
        if onRemovedSignal then
            onRemovedSignal:Fire(previousValue, key)
        end
    end

    if onAddedSignal then
        onAddedSignal:Fire(dataHandler, key)
    end

    return dataHandler
end

methods.Delete = function<T, U, V>(self : classType<T, U, V>, key : T) : U?
    local removed = self._table[key]

    if removed ~= nil then
        local onRemovedSignal : signal.classType<U, T>? = rawget(self :: any, "_onRemovedSignal")
        local path, replicaContext = util.solvePath(self)

        if replicaContext.type == "server" then
            table.insert(path, key)

            replicaContext.replica:Set(path, nil, true)
        end

        self._table[key] = nil

        util.destroyDataHandler(removed)

        if onRemovedSignal then
            onRemovedSignal:Fire(removed, key)
        end
    end

    return removed
end

-- array methods

methods._UpdateKeys = function<T, U, V>(self : classType<T, U, V>)
    local function updatePath(dataHandler : util.dataHandler, key : any?)
        if key then
            rawset(dataHandler :: any, "_key", key)
        end

        local replicaContext : util.replicaContext? = rawget(dataHandler :: any, "_replicaContext")

        if replicaContext and replicaContext.type == "client" then
            if dataHandler._onPathChanged then
                dataHandler._onPathChanged()
            end

            local _, table_ = util.isTable(dataHandler)

            if table_ then
                for key, dataHandler : util.dataHandler in pairs(table_) do
                    updatePath(dataHandler)
                end
            end
        end
    end

    for key, dataHandler : util.dataHandler in ipairs(self._table) do
        local tableClass : util.dataHandler? = rawget(dataHandler :: any, "_tableClass")

        if tableClass then
            updatePath(tableClass, key)
        end

        updatePath(dataHandler, key)
    end
end

methods.Insert = function<T, U, V>(self : classType<T, U, V>, value : V, position : number?) : U
    local path, replicaContext = util.solvePath(self)
    local onAddedSignal : signal.classType<U, T>? = rawget(self :: any, "_onAddedSignal")
    
    position = position and math.floor(position)
    position = position and (if position > #self._table then #self._table + 1
        elseif position <= 0 then 1 else position) or #self._table + 1
    
    local dataHandler, rawDataWrapper = self._transformPlayerDataField(value, position :: T, self)
    table.insert(self._table, position, dataHandler)
    
    if replicaContext.type == "server" then
        replicaContext.replica:TableInsert(path, rawDataWrapper, position)
    end
    
    self:_UpdateKeys()

    if onAddedSignal then
        onAddedSignal:Fire(dataHandler, position :: T)
    end

    return dataHandler
end

methods.Remove = function<T, U, V>(self : classType<T, U, V>, position : number?) : U?
    if #self._table > 0 then
        local path, replicaContext = util.solvePath(self)
        
        position = position and math.floor(position)
        position = position and (if position > #self._table then #self._table
            elseif position <= 0 then 1 else position) or #self._table
            
        local removed = table.remove(self._table, position)

        if replicaContext.type == "server" then
            replicaContext.replica:TableRemove(path, position)
        end
        
        if removed ~= nil then        
            util.destroyDataHandler(removed)

            self:_UpdateKeys()

            local onRemovedSignal : signal.classType<U, T>? = rawget(self :: any, "_onRemovedSignal")

            if onRemovedSignal then
                onRemovedSignal:Fire(removed, position :: T)
            end
        end

        return removed
    end

    return nil
end

methods.Find = function<T, U, V>(self : classType<T, U, V>, needle : U | V, init : number?) : number?
    local index = table.find(self._table, needle, init)

    if not index then
        for i = init or 1, #self._table do
            local rawDataWrapper = self._rawDataWrapper.value[i]
            
            if rawDataWrapper.value == needle then
                index = i
    
                break
            end
        end
    end

    return index
end

return module
