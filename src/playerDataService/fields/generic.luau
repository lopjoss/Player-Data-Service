local signal = require("../../Signal")
local util = require("../util")
local replica = require("../../Replica")

type onChangedCallback<T> = (value : T, previousValue : T) -> ()
type classContent<T> = {
    _value : T,
    _onChangedSignal : signal.classType<T, T>?,
    _replicaContext : util.replicaContext?,
    _replicaConnection : replica.replicaConnection?,
    _parent : util.dataHandler?,
    _key : any,
    _onPathChanged : (() -> ())?,
    _rawDataWrapper : util.rawDataWrapper<T>,
    _onDestroyed : (() -> ())?,
    _onSet : ((value : T) -> ())?,
    _onDestroyedInheritor : (() -> ())?
}
export type classMethods<T, U> = {
    Set : (self : U, value : T) -> (),
    OnChanged : (self : U) -> signal.classType<T, T>,
    GetRawValue : (self : U) -> T,
}
export type publicClassType<T> = classMethods<T, publicClassType<T>>
export type classType<T> = classContent<T> & classMethods<T, classType<T>>

local module = {}
local methods = {} :: classMethods<unknown, classType<unknown>>
module.__index = methods

module.new = function<T>(
    value : T,
    replicaContext : util.replicaContext,
    key : any,
    parent : util.dataHandler?,
    rawDataWrapper : util.rawDataWrapper<T>,
    onSet : ((value : T) -> ())?
) : classType<T>
    local classContent : classContent<T> = {
        _value = value,
        _onChangedSignal = nil,
        _replicaContext = replicaContext,
        _key = key,
        _parent = parent,
        _rawDataWrapper = rawDataWrapper,
        _onSet = onSet,
    }
    local self = setmetatable(classContent, module) :: classType<T>

    classContent._onDestroyed = function()
        if self._onChangedSignal then
            self._onChangedSignal:Destroy()
        end

        if self._onDestroyedInheritor then
            self._onDestroyedInheritor()
        end
    end

    if replicaContext.type == "client" then
        local function onPathChanged()
            if self._replicaConnection then
                self._replicaConnection:Disconnect()
            end

            local path = util.solvePath(self)
    
            self._replicaConnection = replicaContext.replica:OnSet(path, function(value, _, isTableSetOp : boolean?)
                if not isTableSetOp then
                    self:Set(value)
                end
            end)
        end

        onPathChanged()

        classContent._onPathChanged = onPathChanged
    end

    return self
end

methods.Set = function<T>(self : classType<T>, value : T)
    local path, replicaContext = util.solvePath(self)
    local previousValue = self._value

    self._value = value
    if replicaContext.type == "server" then
        replicaContext.replica:Set(path, value)
    end

    if self._onSet then
        self._onSet(value)
    end

    if self._onChangedSignal then
        self._onChangedSignal:Fire(self._value, previousValue)
    end
end

methods.OnChanged = function<T>(self : classType<T>) : signal.classType<T, T>
    if self._onChangedSignal then
        return self._onChangedSignal
    else
        local signal = signal.new()

        self._onChangedSignal = signal

        return signal
    end
end

methods.GetRawValue = function<T>(self : classType<T>) : T
    return self._value
end

return module
