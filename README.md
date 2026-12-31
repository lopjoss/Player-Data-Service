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
    reward: number | { item: string },
    exploredTiles: buffer,
    lastClaim: number?,
    newPlayer : boolean?,
}>

local template: Schema = {
    coins = pds.leaderboard(0, "Coins"),
    music = true,
    inventory = {},
    missions = {},
    reward = pds.composite({ item = "Sword" }),
    exploredTiles = buffer.create(32),
    lastClaim = pds.optional("number"),
    newPlayer = true,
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

data.coins:OnValueChanged():Connect(function(newValue, oldValue)
    print(`Received {newValue - oldValue} coins`)
end)
```

### **⚠️ WARNING ⚠️**

This library is quite complex for Luau's type checker, so to avoid error types I recommend increasing luau's type complexity limit by adding this to your VSCode settings.json:

```json
"luau-lsp.fflags.override": {
    "LuauTarjanChildLimit": "200000",
    "LuauTypeInferIterationLimit": "200000"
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

### **⚠️ WARNING ⚠️**

Reconciliation restores missing template entries, including array and dictionary entries. Use empty tables as defaults for collections whose entries can be removed.

Returns a table with the `client` and `server` APIs. Each API is only available in its matching environment; the other is `nil`.

</details>

<details>
<summary><code>processSchema&lt;T&gt;: type</code></summary>


A type function that prepares your schema for optional fields, leaderboards, unions and intersections. Use this to define the type of your player data template given to `.init` if it contains any of these.

</details>

<details>
<summary><code>optional(typeName): rawDataWrapper&lt;nil&gt;</code></summary>


Use `optional(typeName)` when a field or table entry should be `nil` by default. Accepts `"number"`, `"string"`, `"boolean"`, `"table"`, or `"buffer"`.

```luau
local pds = require(game.ReplicatedStorage.Libs.PlayerDataService.Main)

type Schema = pds.processSchema<{ rank: number? }>

local template: Schema = {
    rank = pds.optional("number")
}
```

To give `rank` a non-nil default, assign the value directly, e.g. `rank = 1`.

</details>

<details>
<summary><code>composite(value): rawDataWrapper&lt;T&gt;</code></summary>


Use `composite(value)` for a union or intersection in the template or when adding an entry.

```luau
local pds = require(game.ReplicatedStorage.Libs.PlayerDataService.Main)

type Schema = pds.processSchema<{ reward: number | { item: string } }>

local template: Schema = {
    reward = pds.composite({ item = "Sword" })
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
<summary><code>getOfflineDataAsync(userId: number): RawPlayerData</code></summary>


Returns a copy of the player's data without handlers. Raises an error if the profile is missing or the read fails.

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
<summary><code>optional(typeName): OptionalWrapper</code> / <code>composite(value): CompositeWrapper</code></summary>


The same wrapper helpers as the Service API.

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
<summary><code>optional(typeName): OptionalWrapper</code> / <code>composite(value): CompositeWrapper</code></summary>


The same wrapper helpers as the Service API.

</details>


### Data handler APIs

#### Values

<div><strong>Shared</strong></div>
<details><summary><code>GetRawValue(): RawValue</code></summary>

Returns the current value. Tables and buffers are returned as copies.

</details>
<details><summary><code>SetValue(value)</code></summary>

Replaces the current value.

</details>
<details><summary><code>OnValueChanged(): Signal&lt;NewValue, PreviousValue&gt;</code></summary>

Returns a signal that fires whenever the field's value is set. Callbacks receive `(newValue, previousValue)`.

</details>

<div><strong>Number</strong></div>
<details><summary><code>Increment(amount)</code> / <code>Decrement(amount)</code></summary>

Adds or subtracts `amount` from the current value.

</details>
<details><summary><code>GetLeaderboardAsync(size: number?): {leaderboardEntry}</code></summary>

Returns the top `size` entries as an array indexed by rank, or all cached entries up to `maxLeaderboardEntries` if `size` is omitted. Each entry has numeric `userId`, `rank`, and `points` fields. Yields if the first sync is still pending.

</details>
<details><summary><code>GetLeaderboardRankAsync(): number?</code></summary>

Returns the player's rank in the configured leaderboard, or `nil` if they have no entry within `maxLeaderboardEntries`. Yields if the first sync is still pending.

</details>

<div><strong>Boolean</strong></div>
<details><summary><code>Toggle()</code></summary>

Sets the value to `not currentValue`. For an empty optional boolean, this sets the value to `true`.

</details>

#### Tables

<div><strong>Shared</strong></div>
<details><summary><code>GetEntry(key): Handler?</code></summary>

Returns the handler at an array index or dictionary key, or `nil` if there is no entry.

</details>
<details><summary><code>Iterate(): () -&gt; (Key?, Handler)</code></summary>

Returns an iterator that yields `(key, handler)` for each entry.

```lua
for itemId, item in data.inventory:Iterate() do
    print(itemId, item.amount:GetRawValue())
end
```

</details>
<details><summary><code>GetRawTable(): RawTable</code></summary>

Returns a copy of the table with raw values.

</details>
<details><summary><code>ReplaceAll(values): TableHandler</code></summary>

Replaces all entries and returns the table handler. The replacement creates new entry handlers, including for keys already in the table.

</details>
<details><summary><code>OnEntryAdded(): Signal&lt;Handler, Key&gt;</code> / <code>OnEntryRemoved(): Signal&lt;Handler, Key&gt;</code></summary>

Returns a signal that fires when an entry is added or removed, respectively. Callbacks receive `(handler, key)`.

</details>

<div><strong>Dictionary</strong></div>
<details><summary><code>SetInDict(key, value): Handler</code></summary>

Adds or replaces the entry and returns the new handler.

</details>
<details><summary><code>DeleteFromDict(key): Handler?</code></summary>

Removes the entry and returns its former handler, or `nil` if there was no entry.

</details>

<div><strong>Array</strong></div>
<details><summary><code>InsertInArray(value, position?): Handler</code></summary>

Inserts the value and returns its new handler. Omit the position to append. A supplied position is clamped between 1 and the array length plus 1.

</details>
<details><summary><code>RemoveFromArray(position?): Handler?</code></summary>

Removes the entry and returns its former handler, or `nil` if the array is empty. Omit the position to remove the last entry. A supplied position is clamped between 1 and the array length.

</details>
<details><summary><code>FindInArray(handler | rawValue, init?): number?</code></summary>

Returns the first matching index, or `nil` if no match is found. Pass the entry's handler, a raw non-table value, or the original wrapper. Buffers match by content. Use `init` to start the search at a specific index.

</details>

<div><strong>Optional table</strong></div>
<details><summary><code>GetTable(): TableHandler?</code></summary>

Returns the table handler, or `nil` if the field is empty.

</details>
<details><summary><code>SetTable(table?): OptionalTableHandler</code></summary>

Replaces the table or clears it when given `nil`. Returns the optional table handler.

</details>
<details><summary><code>OnTableChanged(): Signal&lt;TableHandler?&gt;</code></summary>

Returns a signal that passes the table handler or `nil` when the table is replaced or cleared.

</details>
