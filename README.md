# Player Data Service

Player Data Service is a typed, easy to use player data management library for Roblox. It features ProfileStore saving, automatic & real time client replication, persistant data operation scheduling, and leaderboards.

## Setup

Create one shared configuration ModuleScript, such as `ReplicatedStorage.PlayerDataService`:

```lua
local RunService = game:GetService("RunService")
local pds = require(game.ReplicatedStorage.Libs.PlayerDataService.Main)

type Schema = pds.processSchema<{
    coins: number,
    music: boolean,
    inventory: {[string]: {amount: number}},
    missions: {string},
    lastClaim: number?,
    newPlayer : boolean?,
}>

local template: Schema = {
    coins = pds.leaderboard(0, "Coins"),
    music = true,
    inventory = {},
    missions = {},
    lastClaim = pds.emptyOptional("number"),
    newPlayer = pds.optional(true),
}

return pds.init<<Schema>>(template, {
    storeName = "MyGame",
    useMock = RunService:IsStudio(),
})
```

Then require that module in a server script and get its server API to manage player data on the server:

```lua
local Players = game:GetService("Players")
local pds = require(game.ReplicatedStorage.PlayerDataService).server

local function onPlayerAdded(player: Player)
    local data = pds.getPlayerDataAsync(player)
    data.coins:Increment(10)
end

Players.PlayerAdded:Connect(onPlayerAdded)

for _, player in Players:GetPlayers() do
    task.spawn(onPlayerAdded, player)
end
```

To receive player data changes, require the same module in a local script and get its client API.

```lua
local pds = require(game.ReplicatedStorage.PlayerDataService).client
local data = pds.getPlayerDataAsync()

data.coins:OnChanged():Connect(function(newValue, oldValue)
    print(`Received {newValue - oldValue} coins`)
end)
```

### **⚠️ WARNING ⚠️**

This library is quite complex for Luau's type checker, so to avoid error types I recommend increasing luau's type complexity limit by adding this to your VSCode settings.json:

```json
"luau-lsp.fflags.override": {
    "LuauTarjanChildLimit": "100000"
}
```

## APIs

### Service API


<details>
<summary><code>init(template, configs?): { server: ServerAPI, client: ClientAPI }</code></summary>


Initializes the service using your data template and an optional config table. Call once from your shared configuration module.

The `configs` table supports these options.

| Option | Default | Meaning |
| --- | --- | --- |
| `storeName` | `"PlayerStore"` | DataStore name |
| `useMock` | `false` | Use temporary profile storage and skip leaderboard writes |
| `dontReconcile` | `false` | Don't fill missing defaults |
| `leaderboardsSyncInterval` | `60` | Seconds between leaderboard refreshes |
| `maxLeaderboardEntries` | `100` | Maximum number of entries per leaderboard |

Returns a table with the `client` and `server` APIs. Each API is only available in its matching environment; the other is `nil`.

</details>

<details>
<summary><code>processSchema&lt;T&gt;: type</code></summary>


A type function that prepares your schema for optional fields and leaderboards. Use this to define the type of your player data template given to `.init` if it contains either.

</details>

<details>
<summary><code>optional(value): rawDataWrapper&lt;T&gt;</code></summary>


Returns an optional-field wrapper containing `value`. Use this in your player data template, or when adding a value to a table, when a value must be optional without being `nil` by default. If you want your value to default to `nil`, see `.emptyOptional`.

For example if you have a numeric optional field called `rank`:

```luau
local pds = require(game.ReplicatedStorage.Libs.PlayerDataService.Main)

type Schema = pds.processSchema<{ rank: number? }>

local template: Schema = {
    rank = pds.optional(1)
}
```

You can make it default to 1 like this. Assigning solely just `1` to it is invalid.

</details>

<details>
<summary><code>emptyOptional(typeName): rawDataWrapper&lt;nil&gt;</code></summary>


Returns an optional-field wrapper containing `nil`. Accepts `"number"`, `"string"`, `"boolean"`, `"table"`, or `"any"`. Use this instead of `.optional(nil)`. This function is used in the same context as `.optional`, but instead for optional values where you'd want it to default to `nil`.

For example if you want a numeric optional field `rank` default to `nil`:

```luau
local pds = require(game.ReplicatedStorage.Libs.PlayerDataService.Main)

type Schema = pds.processSchema<{ rank: number? }>

local template: Schema = {
    rank = pds.emptyOptional("number")
}
```

</details>


<details>
<summary><code>leaderboard(value, storeName): leaderboardWrapper&lt;T&gt;</code></summary>


Marks a numeric field in your data template as a leaderboard score and uses the named OrderedDataStore to store scores. Use a separate store name for each field. Leaderboard fields can be nested at fixed paths and their scores must be integers.

For example if you want field `coins` to have leaderboard functionalities linked to a OrderedDataStore called `Coins`:

```luau
local pds = require(game.ReplicatedStorage.Libs.PlayerDataService.Main)

type Schema = pds.processSchema<{ coins: number }>

local template: Schema = {
    coins = pds.leaderboard(0, "Coins")
}
```

For an optional numeric field, setting an optional score to `nil` or deleting the field submits a removal.

</details>


### Server API


Available through the initialized module's `.server` table.

<details>
<summary><code>getPlayerDataAsync(player): PlayerData</code></summary>


Waits for the player's data and returns its handlers. Raises an error if loading fails or the player leaves before it finishes.

</details>

<details>
<summary><code>createScheduler(handler, delaySeconds): (Handler, string)</code></summary>


Returns `(scheduledHandler, schedulerId)`. Calls made on the scheduler are queued and executed in order after the delay, measured from scheduler creation. If the delay expires while the player is offline, queued calls run when they rejoin.

```lua
local scheduler, id = pds.createScheduler(data.coins, 60)

scheduler:Increment(100)
```

### **⚠️ WARNING ⚠️**
Only use single method calls on schedulers. The scheduler keeps the normal handler type, but its actual runtime value isn't the handler and methods called on it always return nothing. So chaining, getters, or signals can't be utilized.

</details>

<details>
<summary><code>destroyScheduler(schedulerId, player?)</code></summary>


Cancels a scheduler and all its operations in a loaded profile. Omit `player` to search loaded profiles.

</details>

<details>
<summary><code>onLeaderboardsSync(callback)</code></summary>


Calls `callback()` after the server refreshes the leaderboards.

</details>

<details>
<summary><code>optional(value): rawDataWrapper&lt;T&gt;</code> / <code>emptyOptional(typeName): rawDataWrapper&lt;nil&gt;</code></summary>


The same wrapper helpers as the Service API, available without requiring the library module again.

</details>


### Client API


Available through the initialized module's `.client` table.

<details>
<summary><code>getPlayerDataAsync(): PlayerData</code></summary>


Waits for the local player's replicated data and returns its data handlers. Client changes are not sent back to the server.

</details>

<details>
<summary><code>onLeaderboardsSync(callback)</code></summary>


Calls `callback()` when the client receives a leaderboard refresh.

</details>

<details>
<summary><code>optional(value): rawDataWrapper&lt;T&gt;</code> / <code>emptyOptional(typeName): rawDataWrapper&lt;nil&gt;</code></summary>


The same wrapper helpers as the Service API.

</details>


### Data handler APIs

#### Values

<div><strong>Shared</strong></div>
<details><summary><code>GetRawValue(): T</code></summary>

Returns the current value.

</details>
<details><summary><code>Set(value)</code></summary>

Replaces the current value.

</details>
<details><summary><code>OnChanged(): Signal&lt;T, T&gt;</code></summary>

Returns a signal. Callbacks connected to it receive `(newValue, previousValue)`.

</details>

<div><strong>Number</strong></div>
<details><summary><code>Increment(amount)</code> / <code>Decrement(amount)</code></summary>

Adds or subtracts `amount` from the current value.

</details>
<details><summary><code>GetLeaderboardAsync(size: number?): {leaderboardEntry}</code></summary>

Returns the top `size` entries as an array indexed by rank, or all entries if `size` is omitted. Each entry has numeric `userId`, `rank`, and `points` fields. Yields if the first sync is still pending.

</details>
<details><summary><code>GetLeaderboardRankAsync(): number?</code></summary>

Returns the player's rank in the configured leaderboard, or `nil` if they have no entry. Yields if the first sync is still pending.

</details>

<div><strong>Boolean</strong></div>
<details><summary><code>Toggle()</code></summary>

Sets the value to `not currentValue`. For an empty optional boolean, this sets the value to `true`.

</details>

#### Tables

<div><strong>Shared</strong></div>
<details><summary><code>Get(key): Handler</code></summary>

Returns the handler at the given key or index, or `nil` if there is no entry.

</details>
<details><summary><code>Iterate(): () -&gt; (K?, Handler)</code></summary>

Returns an iterator that yields `(key, handler)` for each entry.

```lua
for itemId, item in data.inventory:Iterate() do
    print(itemId, item.amount:GetRawValue())
end
```

</details>
<details><summary><code>GetRawValue(): {[T]: V}</code></summary>

Returns a plain table of the table's values.

</details>
<details><summary><code>SetSelf(values): TableHandler</code></summary>

Replaces all entries and returns the table handler. The replacement creates new entry handlers, including for keys already in the table.

</details>
<details><summary><code>OnAdded(): Signal&lt;Handler, T&gt;</code> / <code>OnRemoved(): Signal&lt;Handler, T&gt;</code></summary>

Returns the signal for additions or removals. Each callback receives `(handler, key)`.

</details>

<div><strong>Dictionary</strong></div>
<details><summary><code>Set(key, value): Handler</code></summary>

Adds or replaces the entry and returns the new handler.

</details>
<details><summary><code>Delete(key): Handler?</code></summary>

Removes the entry and returns its former handler, or `nil` if there was no entry.

</details>

<div><strong>Array</strong></div>
<details><summary><code>Insert(value, position?): Handler</code></summary>

Inserts the value and returns its new handler. Omit the position to append. A supplied position is clamped between 1 and the array length plus 1.

</details>
<details><summary><code>Remove(position?): Handler?</code></summary>

Removes the entry and returns its former handler, or `nil` if the array is empty. Omit the position to remove the last entry. A supplied position is clamped between 1 and the array length.

</details>
<details><summary><code>Find(handler | value, init?): number?</code></summary>

Returns the first matching index, or `nil` if no match is found. For non-table entries, pass the raw value or its handler. For table entries, pass the entry's handler. Use `init` to start the search at a specific index.

</details>

<div><strong>Optional table</strong></div>
<details><summary><code>Get(): TableHandler?</code></summary>

Returns the inner table handler, or `nil` if the field is empty.

</details>
<details><summary><code>Set(table | nil): OptionalTableHandler</code></summary>

Replaces the inner table or clears it when given `nil`. Returns the outer optional table handler.

</details>
<details><summary><code>OnChanged(): Signal&lt;TableHandler?&gt;</code></summary>

Returns a signal that passes the new inner handler or `nil` when the table is replaced or cleared. Subscribe to child handlers for changes within the table.

</details>
