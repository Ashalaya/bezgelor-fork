# Live events and the SuperMall-in-the-Sky

## The switch

A live event (a holiday) is a row of `apps/bezgelor_data/priv/data/designed_live_events.json`: an id, the client's LiveEvent
and PublicEvent rows, the worlds only it opens, and vendor and store tags (none read yet). Its open-world units are
in `designed_live_event_spawns.json`. `BezgelorWorld.LiveEvents.active?/1` answers whether it is on, and everything of an event
asks it.

| Layer | Set by | Lasts |
|---|---|---|
| Calendar | the date rules below | the dates |
| Configuration | `config :bezgelor_world, :live_events`, `LIVE_EVENTS=winterfest` in a release; none by default | the configuration |
| GM override | `/c holiday <id> on`, `off` or `auto` (permission `events.manage`) | until the server restarts |

A change applies at once. The open worlds put up or take down the event's units; players are sent
ServerPublicEventTriggerUiUpdates (also at login); the instances of a closed event's worlds send their players back to
where they came from, and a character that logged out inside one logs in at that place.

## The calendar

`BezgelorWorld.LiveEvents.Calendar` reads `apps/bezgelor_data/priv/data/designed_event_calendar.json`, or the file
`LIVE_EVENT_CALENDAR` names (`off` for none). It checks as the server starts and every minute, so an event begins and
ends within a minute of its time, with no restart.

| Field of a rule | Meaning |
|---|---|
| `event` | an id of `designed_live_events.json` |
| `start`, `end` | the first and last day, both counted: `MM-DD` when yearly (the span may cross the new year), else `YYYY-MM-DD` |
| `yearly` | the rule repeats every year |
| `utc_offset_hours` | midnight at this offset bounds the days; 0 when absent |

| Event | Dates | |
|---|---|---|
| Winterfest | 16 December to 1 January, every year, midnight Pacific (UTC-8) | a chosen date: the 2015 retail run |

An event is on when the calendar or the configuration has it, unless a GM override says otherwise. The client holds no
retail calendar, so every date is chosen.

What an operator needs to know:

* The offset is fixed, not a time zone. Winterfest's -8 is Pacific Standard Time, which holds from November to March,
  so daylight saving cannot move its two edges (08:00 UTC on 16 December and on 2 January). A rule that crosses a
  change of clocks would be an hour out on one side.
* The rules are read once, when the server starts. A rule that cannot be read is logged and left out; a calendar file
  that cannot be read leaves no rules, and no event comes on by date (it is logged as `calendar ... not read`).
* The clock is the host's UTC clock. A check that fails is logged and the next one runs a minute later.
* When an event closes, everyone inside its world is sent back where they came from, the units go from the cities and
  the way in is refused.
* `/c holiday <id> on|off|auto` is kept in memory: a restart forgets it, and the calendar decides again. To keep an event
  closed over a restart inside its dates, start the server with `LIVE_EVENT_CALENDAR=off` (and without `LIVE_EVENTS`).
  To keep it open whatever the date, `LIVE_EVENTS=winterfest` (it then also stays open after 1 January until removed).

## Winterfest

| | |
|---|---|
| Client rows | LiveEvent 14, PublicEvent 671 (the holiday), World 3094 `Map\ProtostarWinterfest` |
| Cities | Papa Phineas (68648, 68652) and the SuperMall Teleporter (68653, 68654) in Illium's Parade Grounds and Thayd's Shindig Hollow, at WorldLocation2 49200 to 49203 |
| The mall | a private expedition for one to five players, level 10 and up (InstancePortal 181), entered by the teleporter, no group finder queue (`instances/protostar-supermall.json`) |
| Way out | the Mall Exit Portal (68926, InstancePortal 182); `/c leave` works too |
| Standing cast | greeter, Papa Phineas' hologram, shoppers, two gather markers: designed positions |

Terrain: `tools/terrain/extract_terrain.py` includes the maps of the events' own worlds. A server needs
`ProtostarWinterfest.bzt` and `.bzz` beside its other terrain files. Upper floors of the mall are partly props, which
the server cannot see.

ColdCash is CurrencyType 9, a character currency capped at the client's 5,000 (`character_currencies.cold_cash`),
sent with the character's money at login and with each change. `/c currency character add coldcash <amount>` grants
it for testing.

Quests: "To the Lofty Outlet" (9829 Dominion, 9830 Exile; level 10, daily) is given and received by Papa Phineas in
the capital. Its first step is entering the Grand Entrance; the second, "see all there is to see", counts at Papa
Phineas' hologram in the mall (designed). It pays 50 ColdCash.

Not built: the mall's events, its vendor, holiday dailies in the cities, city decoration.

## Virtual item objectives (types 22, 28 and 2)

A public event objective can count items that are not in a player's bags. The client table names
three such types and, until now, nothing on the server counted any of them:

| Type | Engine name | `objectId` is | What counts |
|---|---|---|---|
| 22 | `:virtual_collect` | a VirtualItem id (`virtual_items.json`; the objective texts print it as `$(vitem=N)`) | a pickup of that item |
| 28 | `:virtual_item_deposit` | a PublicEventVirtualItemDepot id (`public_event_virtual_item_depots.json`) | a deposit at that depot, of the depot's items the player held |
| 2 | `:collect_item` | a TargetGroup id (all three non-zero rows of the client table; none is an Item2 id) | an item looted off a creature of that group |

**Where an item comes from.** No client table links a creature to a VirtualItem: the objective's
`targetGroupIdRewardPane` (expanded to the creatures of the group) is the only place the designers
recorded it, and where the group names none the creatures the objective's text names
(`$m(creature=N)`, `$(creature=N)`) are taken. A deposit's depot creature does not yield its own
items; it takes them. `BezgelorData.PublicEvents.virtual_source_units/1` and
`BezgelorWorld.PublicEvent.relied_units/1` are that reading, and a test holds every unit they rely
on to the spawn and instance data (a unit the world places nowhere makes the objective
unfinishable; the ones no document here places are listed in the test with the document that will).

**How the pickup reaches the client.** There is no packet of its own: the client's message table has
no virtual item message beside the loot ones, and the item arrives as a loot pinata
(LootItemType VirtualItem, the default pinata creature) which the corpse "explodes"; looting it
(`ClientLootItem`/`ClientLootVacuum`) is the progress and the only message that carries the item's
id. The pinata's flight and burst are the client's own loot animation; the tables give the virtual
item a name, an icon and a quality, and no sound, animation or effect of its own was found for
either a pickup or a deposit — nothing to send beyond the loot grant that is already sent.

**The flow.** `Zone.Loot.killed/4` and `Zone.Instance.virtual_item_drops/3` ask the running events
what a unit yields (`Zone.PublicEvents.virtual_yields/3`), drop it as the player's own pinata, and
`Zone.Loot`'s `deliver/4` on the pickup credits `{:virtual_item, item, count}` for every running
event (`Zone.PublicEvents.virtual_picked_up/5`). A depot creature, used either way —
`ClientActivateUnit` or `ClientEntityInteraction` — credits `{:virtual_deposit, depot}`
(`Zone.PublicEvents.virtual_deposited/4`). `PublicEvent.credit/6` holds the pickup in the event's
`virtual_items` (per player, per item) and takes a deposit out of it; the objective's status carries
the depot's items and what the event has been given (client data type 3, VirtualItemDepot). The hold
belongs to the event: it is cleared when the event finishes or resets.

**What is chosen, not derived.** Which unit yields a deposit's items, that a deposit takes the whole
held amount (a surplus past the objective's count is lost), that the hold is not kept across a
logout, and that a pickup sends the members nothing (it moves no count) are our readings; they,
with their bases, are in `docs/design/designed-values.md` under Open-world public events. The
registry's rows are `public_event_objectives.json` `values[2]`, `values[22]` and `values[28]`.

## Not Winterfest

The Galactic Shoppers and Galactic Browsers of Thayd (Creature2 47757 to 47770 and 47784 to 47787) are the targets of
the Thayd challenge "Fortune's Advertising" (ClientChallenge 1003, TargetGroup 7992), not holiday units. They stay
in the world all year.
