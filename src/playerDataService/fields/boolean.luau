local generic = require("./generic")
local util = require("../util")

export type classMethods<T> = {
    Toggle : (self : T) -> ()
}
export type publicClassType<T> = generic.publicClassType<T> & classMethods<publicClassType<T>>
export type classType<T> = generic.classType<T> & classMethods<classType<T>>

local methods = setmetatable({}, generic) :: classMethods<classType<boolean?>>

local module = {}
module.__index = methods

module.new = function<T>(value : T, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<T>) : classType<T>
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), module) :: any
end

methods.Toggle = function(self : classType<boolean?>)
    self:Set(not self._value)
end

return module
