# Live events and the SuperMall-in-the-Sky

## The switch

A live event (a holiday) is a row of `apps/bezgelor_data/priv/data/designed_live_events.json`: an id, the client's LiveEvent
and PublicEvent rows, the worlds only it opens, its quest categories, and vendor and store tags (none read yet). Its
open-world units are in `designed_live_event_spawns.json`. `BezgelorWorld.LiveEvents.active?/1` answers whether it is on,
and everything of an event asks it.

| Layer | Set by | Lasts |
|---|---|---|
| Calendar | the date rules below | the dates |
| Configuration | `config :bezgelor_world, :live_events`, `LIVE_EVENTS=winterfest` in a release; none by default | the configuration |
| GM override | `/c holiday <id> on`, `off` or `auto` (permission `events.manage`) | until the server restarts |

A change applies at once. The open worlds put up or take down the event's units (all but the characters that take in a
quest, see "After the end"); players are sent
ServerPublicEventTriggerUiUpdates (also at login); the instances of a closed event's worlds send their players back to
where they came from, and a character that logged out inside one logs in at that place.

## An event's quests

A quest of an event is offered only while the event is on (`BezgelorWorld.Quest.LiveEventGivers`). A quest belongs to an
event when the event names it (`quest_ids`), when a unit the event puts up gives it, when Quest2 `questCategoryId` is one of
the event's (`quest_category_ids`), or when a step needs a decoration that only the event unlocks.

| Event | Quests | Offered here without the event before this rule |
|---|---|---|
| `shades_eve` | 26: category 68, and "Trick or Treat" (9732, 9772) | 9586, 9588, 9590, 9592, 9645, 9686, 9688, 9705, 9744, 9772 in Thayd; 9587 and 9687 in Illium |
| `winterfest` | 20: category 69 without the SuperMall's two, and "Commercial Caroling" (10459, 10460) | none by a giver; 9752 to 9757 could be taken by a client that asked for them |
| `supermall` | 9829, 9830 | none |
| `starfall`, `hoverboard_zprix`, `residence_renovation` | 12, 3 and 14 | none: no giver stands, or the client's own prerequisite holds them back |

While the event is off its quests are refused by a giver, a share, a communicator call, the client's task list and a push by
the server. A giver that stands all year is out of view then, because the client draws the offer mark by itself. A player
who holds a quest keeps it. Where the giver stands all year (Shade's Eve), the holder still sees it and can hand the quest
in. Where the event puts the giver up, it leaves with the event, except for a player who has a finished quest to hand in
to it ("After the end"): the 14 Winterfest quests that have a giver here (9758, 9759, 10034, 10035, 10414 to 10418, 10432,
10447, 10448, 10459, 10460) and the SuperMall's two (9829, 9830). `/c quest add` is a tester command and still
gives any quest. When an event starts or ends, the players in the world see the givers come or go at once.

Starfall, the zPrix and Residence Renovation are switches for their quests only, Shade's Eve for its quests and its skies in
Thayd and Illium: they have no dates, and no units, vendors or stages of their own.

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
  the way in is refused. The characters that take in a quest stay for the players who have it finished ("After the end").
* `/c holiday <id> on|off|auto` is kept in memory: a restart forgets it, and the calendar decides again. To keep an event
  closed over a restart inside its dates, start the server with `LIVE_EVENT_CALENDAR=off` (and without `LIVE_EVENTS`).
  To keep it open whatever the date, `LIVE_EVENTS=winterfest` (it then also stays open after 1 January until removed).

## After the end

A quest finished while the event was on can be handed in after it, with no time limit. When an event is off, those of its
open-world units whose creature takes in a quest (Creature2 `questIdReceive`) stay at their places, and only a player who
has such a quest finished and not handed in (Achieved) sees them. For everyone else they are not there: the zone does not
send them, and a request that names one (target, talk, shop, use, emote, hand-in) is not answered. A quest still in
progress does not show them; they appear when it is finished, and they leave again with the hand-in. All other units of the
event go.

A character that takes in a quest comes back 30 seconds after it is killed, during the event and after it: four of them
(68648, 68652, 72416, 72518) can be attacked by the other faction.

They give nothing new: a quest of an event that is off is refused (`BezgelorWorld.Quest.LiveEventGivers`), also when the
same character gives another quest than the finished one. When the event returns the same units stand on, seen by all.

The rule is read from the data and holds for every event whose units are in `designed_live_event_spawns.json`: today the
14 quests of Winterfest with a giver here and the SuperMall's two, which Papa Phineas takes in in the cities, outside the
mall (the client's receiver markers are WorldLocation2 49200 in Illium and 49202 in Thayd). Where:
`BezgelorWorld.Zone.LiveEventHooks.hand_in_defs/1` (which units stay) and
`BezgelorWorld.Zone.VisibilityGates.hand_in_hidden/2` (who sees them). The rule is ours: how retail treated a finished
holiday quest after the holiday is not known (docs/design/designed-values.md).

## Winterfest

| | |
|---|---|
| Client rows | LiveEvent 14, PublicEvent 671 (the holiday), World 3094 `Map\ProtostarWinterfest` |
| Skies | Thayd and Illium have their Winterfest sky (Spell4 83708, 83709) while the event is on; the server puts the aura on whoever is in the city (`Zone.LiveEventAuras`; designed-values, "Live event world auras") |
| Cities | Papa Phineas (68648, 68652) and the SuperMall Teleporter (68653, 68654) in Illium's Parade Grounds and Thayd's Shindig Hollow, at WorldLocation2 49200 to 49203 |
| The mall | a private expedition for one to five players, level 10 and up (InstancePortal 181), entered by the teleporter, no group finder queue (`instances/protostar-supermall.json`) |
| Way out | the Mall Exit Portal (68926, InstancePortal 182); `/c leave` works too |
| Standing cast | greeter, Papa Phineas' hologram, shoppers, two gather markers: designed positions |
| The run | public event 679, started by entering the mall: sixteen steps from the greeter to the last station, with the stations' timed bonuses; the units of every step stand in the instance document |
| Arrival | Phineas Rotostar's welcome (the ProtostarHolidayIntro cinematic, 39.1 s) plays when a player arrives |
| Leaving | the Mall Exit Portal ends the run when the last player is out; the next arrival starts a fresh one |
| The vendor | the Holiday Merchandise Salesbot (72585) beside Papa Phineas in both capitals, selling 69 holiday goods for ColdCash |

Terrain: `tools/terrain/extract_terrain.py` includes the maps of the events' own worlds. A server needs
`ProtostarWinterfest.bzt` and `.bzz` beside its other terrain files. Upper floors of the mall are partly props, which
the server cannot see.

ColdCash is CurrencyType 9, a character currency capped at the client's 5,000 (`character_currencies.cold_cash`),
sent with the character's money at login and with each change. `/c currency character add coldcash <amount>` grants
it for testing.

Quests: "To the Lofty Outlet" (9829 Dominion, 9830 Exile; level 10, daily) is given and received by Papa Phineas in
the capital. Its first step is entering the Grand Entrance; the second, "see all there is to see", counts at Papa
Phineas' hologram in the mall (designed). It pays 50 ColdCash.

Daily rotation: the client's periodic sets 71 and 72 rotate the holiday dailies three a day for each faction
(`Quest.HolidayDailies`, the day changes at the daily reset, 10:00 UTC; the draw is a function of the date).

The 12 city dailies (quest category 69) are given, done and handed in in Illium's Parade Grounds and Thayd's
Shindig Hollow and the districts around them, and their givers, receivers and the units their steps use are in
`designed_live_event_spawns.json` under `events.winterfest.spawns` (`BezgelorWorld.LiveEvents`), so they stand only
while the event is on, but for a finished quest's hand-in ("After the end"). A step that counts more than the client's TargetGroup holds is topped up to its count on its
own markers (`tools/designed_spawns/live_event_top_ups.py`; docs/design/designed-values.md, "A live event's
activation step is topped up to its `count`"). Dicey Deliveries is done that way: its two eight-delivery steps have
eight package recipients standing, two on each of their markers. The other dailies' steps are topped up by the same
command once their own work lands: the event's document names the quests it has been topped up for
(`top_up_quests`), which is the command's default. Each pair is Dominion/Exile:

| Quest | | What the player does |
|---|---|---|
| Dicey Deliveries | 9759 / 9758 | Outfits in the Delivery Worker's Uniform, then delivers packages to the package recipients |
| Snowblower Stoppage | 10034 / 10035 | Equips the Snowblower Power Suit and jumpstarts the stalled Snowblowers |
| Plushie Panic | 10414 / 10415 | Catches the Runaway Plushies |
| Consumerism Converts | 10416 / 10417 | Converts the Vigilant Proselytizer / the Concerned Wood Watcher |
| Rising Returns | 10418 / 10432 | Gathers the Failed Deliveries |
| Skinflint Savings | 10447 / 10448 | Performs `/makeitrain` on the Hesitant Customers |

### The vendor

The Holiday Merchandise Salesbot (Creature2 72585) is Winterfest's shop for ColdCash. It stands 3 metres to the side
of Papa Phineas in Illium (world 22) and Thayd (world 51), at the same height and facing the same way, and it is in
`designed_live_event_spawns.json` under `events.winterfest.spawns`, so it comes and goes with the event like the
quest givers and the mall teleporters. The place is designed: no source records where the retail vendor stood.

It sells the 67 holiday goods whose Item2VendorPrice names ColdCash (CurrencyType 9) as their buy currency, at the
client's prices: 1 ColdCash for the Winterfest Cider (85114), 5 to 100 for the rest, in steps of 5, 10, 20, 25, 30,
50, 75 and 100. The stock and the prices are in the vendor's `designed_vendor_stock.json` addition, and the prices
are the client's, so a purchase charges ColdCash through the ordinary vendor path and a character without enough is
refused. Two more Winterfest goods carry no client buy price and are sold at our own prices, ahead of the 67: the
Proto-Present Turret (85109) for 5 ColdCash and the Orbitron (Snow-Sphere) ground mount (85293) for 100 (`prices` in
the same file). The Sky Remodel (85125) is not sold: it is held off sale until using it is shown to change the plot's sky end to end
(its only effect is the achievement 6873 that using it completes, which unlocks sky 205; see the Sky Remodel note in
designed-values). The second Orbitron (92114) is not sold either. The shop has no source for its contents either: what retail put on it is not in any table, so the list is
the priced goods of the holiday and those, 69 goods in all.

The run: entering the mall starts public event 679, whose first step gathers the group at the greeter's
marker (WorldLocation2 49197). Each run draws its stations from the finished ones (`run.finished` in the 679
entry: the Bargain Basement today), up to five, and then plays the Main Event in the showroom (a gather and
three stages: the Proto-Turrets, the Hyper-Bots and the Proto-Probe). Each station has the units it counts and
the optional bonus it opens (`public_event_definitions.json`); the instance document
(`instances/protostar-supermall.json`) places the units the run relies on, and the Main Event's stage data
(`designed_live_event_stages.json`) places the turrets again for every run and spawns the bots and the probe as
their stages open. A completed run pays ColdCash at its end, on every run: 25 for the Main Event and 10 for each
station won (a station whose time goal failed is not won), and its medal follows the points of the objectives
won, against thresholds worked out for the run (see designed-values.md). A player who stays in the mall after a
finished run starts the next one by leaving and entering again. The stations' own abilities and scripts beyond
what the events already hold are not built for the stations that are not yet finished.

City flavour: the Protostar Cheer Coordinator (Creature2 67507) stands in both capitals while the event is on,
from the contributor data of PR #408 (Quantica) (`designed_live_event_spawns.json`, `events.winterfest.spawns`,
provenance derived, source unconfirmed). Its two units are the whole of that data our file did not already place:
the contributor's other 41 creature ids are the 12 dailies' givers, receivers and targets, which stand here from
the client's own rows, and they are not copied.

"Commercial Caroling" (10459 Dominion, 10460 Exile; level 15, daily) is given and received by the Protostar Cheer
Coordinator (67507), who stands in both capitals while the event is on (see City flavour above). Its one step sends the player to sing at the Protostar Caroling Microphone (item 85112,
HousingDecorInfo 2464) at six different players' houses; the reading and what is not verified are in
[designed-values](designed-values.md), "Winterfest's Commercial Caroling". It pays 25 ColdCash.

Not built: the stations' own events beyond the run's steps. The city decoration: 30 of the contributor's ids (PR #408, Quantica)
have their captured places in Illium and Thayd while Winterfest is on (`designed_live_event_spawns.json`, reference data; the
places and their areas are in designed-values, "City decoration from PR #408"). Snowblower 70903 keeps the client's places.
Client-side decoration (props, effects and emote loops the client draws without a unit) is still unknown to us, except where a
unit's own idle emote is in the client rows. Performance: while Winterfest is on, the capitals hold 249 units in Illium (39
before) and 193 in Thayd (36 before); the zone's creature tick walks every creature unless `CREATURE_TICK_CULL` is set (off by
default), and we have not measured the tick cost of the added units.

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
with their bases, are in `docs/design/designed-values.md` under Public events. The
registry's rows are `public_event_objectives.json` `values[2]`, `values[22]` and `values[28]`.

## Not Winterfest

The Galactic Shoppers and Galactic Browsers of Thayd (Creature2 47757 to 47770 and 47784 to 47787) are the targets of
the Thayd challenge "Fortune's Advertising" (ClientChallenge 1003, TargetGroup 7992), not holiday units. They stay
in the world all year.
