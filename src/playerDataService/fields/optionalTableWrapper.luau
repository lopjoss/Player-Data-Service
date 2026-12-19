local signal = require("../../Signal")
local util = require("../util")
local replica = require("../../Replica")
local table_ = require("./table")

type transformPlayerDataField<T> = (value : any, key : any, parent : table_.classType<any, any, any>?, replicaContext : util.replicaContext) -> (T, util.rawDataWrapper<any>)
type classContent<T, U> = {
    _tableClass : (U & table_.classType<any, any, any>)?,
    _transformPlayerDataField : transformPlayerDataField<U>,
    _onChangedSignal : signal.classType<U?>?,
    _replicaContext : util.replicaContext?,
    _replicaConnection : replica.replicaConnection?,
    _parent : util.dataHandler?,
    _key : any,
    _rawDataWrapper : util.rawDataWrapper<T?>,
    _onPathChanged : (() -> ())?,
    _onDestroyed : (() -> ())?,
}
export type classMethods<T, U, V> = {
    Get : (self : V) -> U?,
    Set : (self : V, value : T?) -> V,
    OnChanged : (self : V) -> signal.classType<U?>,
}
export type publicClassType<T, U> = classMethods<T, U, publicClassType<T, U>>
export type classType<T, U> = classContent<T, U> & classMethods<T, U, classType<T, U>>

local module = {}
local methods = {} :: classMethods<any, {any}, classType<any, {any}>>
module.__index = methods

module.new = function<T, U>(
    tableClass : U?,
    transformPlayerDataField : transformPlayerDataField<U>,
    replicaContext : util.replicaContext,
    key : any,
    parent : util.dataHandler?,
    rawDataWrapper : util.rawDataWrapper<T?>
) : classType<T, U>
    local classContent : classContent<T, U> = {
        _tableClass = tableClass,
        _transformPlayerDataField = transformPlayerDataField,
        _replicaContext = replicaContext,
        _key = key,
        _parent = parent,
        _rawDataWrapper = rawDataWrapper,
    }
    local self = setmetatable(classContent, module) :: classType<T, U>

    classContent._onDestroyed = function()
        if self._onChangedSignal then
            self._onChangedSignal:Destroy()
        end
    end

    if replicaContext.type == "client" then
        local function onPathChanged()
            local replicaConnection : index<classContent<T, U>, "_replicaConnection"> = rawget(self :: any, "_replicaConnection")
            local path = util.solvePath(self)
            
            if replicaConnection then
                replicaConnection:Disconnect()
            end

            self._replicaConnection = replicaContext.replica:OnChange(function(action, onChangedPath, value, key, isTableSetOp : boolean?)
                if action == "Set" and not isTableSetOp and #path == #onChangedPath then
                    for i, key in ipairs(path) do
                        if key ~= onChangedPath[i] then
                            return
                        end
                    end

                    self:Set(value)
                end
            end)
        end

        onPathChanged()

        self._onPathChanged = onPathChanged
    end

    return self
end

methods.Set = function<T, U>(self : classType<T, U>, value : T?) : classType<T, U>
    local replicaContext : util.replicaContext? = rawget(self :: any, "_replicaContext")

    if replicaContext then
        if self._tableClass then
            util.destroyDataHandler(self._tableClass)
        end

        local path = util.solvePath(self)
        
        if value then
            local table_ = table_.new({}, self._transformPlayerDataField, replicaContext, self._key, self._parent, self._rawDataWrapper :: util.rawDataWrapper<T>)
            local rawData : {[any] : util.rawDataWrapper<any>} = {}

            for key, value in pairs(value) do
                local dataHandler, rawDataWrapper = self._transformPlayerDataField(value, key, table_, replicaContext)

                table_._table[key] = dataHandler
                rawData[key] = rawDataWrapper
            end

            self._tableClass = table_

            if replicaContext.type == "server" then
                replicaContext.replica:Set(path, rawData)
            end
        else
            self._tableClass = nil
            
            if replicaContext.type == "server" then
                replicaContext.replica:Set(path, nil)
            end
        end

        if self._onChangedSignal then
            self._onChangedSignal:Fire(self._tableClass)
        end
    end

    return self
end

methods.Get = function<T, U>(self : classType<T, U>) : U?
    return self._tableClass
end

methods.OnChanged = function<T, U>(self : classType<T, U>) : signal.classType<U?>
    if self._onChangedSignal then
        return self._onChangedSignal
    else
        local signal = signal.new()

        self._onChangedSignal = signal

        return signal
    end
end

return module
