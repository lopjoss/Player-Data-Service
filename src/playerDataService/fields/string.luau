local generic = require("./generic")
local util = require("../util")

type classContent = {}
type classMethods = {}
export type classType = generic.classType<string> & classContent & classMethods
export type optionalClassType = generic.classType<string?> & classContent & classMethods

local methods = setmetatable({}, generic) :: classMethods
local optionalMethods = setmetatable({}, generic) :: classMethods

local module = {}
module.__index = methods

local optional = {}
optional.__index = optionalMethods

module.new = function(value : string, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<string>) : classType
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), module) :: any
end

module.newOptional = function(value : string?, replicaContext : util.replicaContext, key : any, parent : util.dataHandler?, rawDataWrapper : util.rawDataWrapper<string?>) : optionalClassType
    return setmetatable(generic.new(value, replicaContext, key, parent, rawDataWrapper), optional) :: any
end

return module
