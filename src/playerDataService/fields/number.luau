local generic = require("./generic")
local util = require("../util")

type classContent = {}
type classMethods<T> = {
    Increment : (self : T, amount : number) -> (),
    Decrement : (self : T, amount : number) -> (),
}
export type classType = generic.classType<number> & classContent & classMethods<classType>
export type optionalClassType = generic.classType<number?> & classContent & classMethods<optionalClassType>

local methods = setmetatable({}, generic) :: classMethods<classType>
local optionalMethods = setmetatable({}, generic) :: classMethods<optionalClassType>

local module = {}
module.__index = methods

local optional = {}
optional.__index = optionalMethods

module.new = function(value : number, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<number>) : classType
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), module) :: any
end

module.newOptional = function(value : number?, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<number?>) : optionalClassType
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), optional) :: any
end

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
