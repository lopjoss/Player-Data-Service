local playerData = require(game.ReplicatedStorage.PlayerDataService).client.getPlayerDataAsync()

playerData.pets:OnEntryAdded():Connect(function(pet)
    print("PET ADDED:", pet)

    pet.mutations:OnEntryAdded():Connect(function(mutation)
        print(`{pet.name:GetRawValue()} GOT A MUTATION: {mutation:GetRawValue()}`)
    end)
end)
