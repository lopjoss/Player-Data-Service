local Players = game:GetService("Players")

local playerDataService = require(game.ReplicatedStorage.PlayerDataService).server

Players.PlayerAdded:Connect(function(player)
	local data = playerDataService.getPlayerDataAsync(player)
	local pet = data.pets:InsertInArray({
		name = "Cat",
		scale = 1,
		mutations = {}
	})

	task.wait(2)

	pet.mutations:InsertInArray("Lava")
	pet.mutations:InsertInArray("T-T")
end)
