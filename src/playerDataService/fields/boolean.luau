local generic = require("./generic")
local util = require("../util")

type classContent = {}
type classMethods<T> = {
    Toggle : (self : T) -> ()
}
export type classType = generic.classType<boolean> & classContent & classMethods<classType>
export type optionalClassType = generic.classType<boolean?> & classContent & classMethods<optionalClassType>

local methods = setmetatable({}, generic) :: classMethods<classType>
local optionalMethods = setmetatable({}, generic) :: classMethods<optionalClassType>

local module = {}
module.__index = methods

local optional = {}
optional.__index = optionalMethods

module.new = function(value : boolean, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<boolean>) : classType
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), module) :: any
end

module.newOptional = function(value : boolean?, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<boolean?>) : optionalClassType
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), optional) :: any
end

methods.Toggle = function(self : classType)
    self:Set(not self._value)
end

optionalMethods.Toggle = function(self : optionalClassType)
    self:Set(not self._value)
end

return module
