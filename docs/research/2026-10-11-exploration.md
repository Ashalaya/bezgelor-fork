# Exploration: datacubes, lore, zone completion and tutorials (2026-10-11)

Wave B. Built together because they share the progression event feed
(`BezgelorWorld.Progress`) and the same question, "what does the client know
about the places the player has been". Diagnoses the first cinematic port
(which stalled the loading screen, issue #30; the fix is the scripting layer's) and adds the datacube,
Galactic Archive, zone map, zone-completion and tutorial systems NexusForever
(NF) has in part or not at all. GitHub #30 is addressed in section 6.

## 1. What a player gets

| | |
|---|---|
| Datacubes, tales, journals | Using a datacube object (press F, or the 2 s "Activate" cast on journals and tales) unlocks it: `ServerDatacubeUpdate` / `ServerDatacubeVolumeUpdate`, the Lore window and the chat/HUD "new datacube" alert. Kept across relogs (`ServerDatacubeUpdateList` at login). |
| Galactic Archive | Quests, path missions and achievements open archive entries and articles (`ServerGalacticArchiveUpdate`); the client raises "new entry" and plays its tutorial; reading an article is saved. Title rewards come with entries and articles. |
| Zone map | Walking reveals the fog-of-war map (`ServerZoneMap`), saved per character; revealing a whole zone map completes its "Map Maker" achievement. |
| Zone completion | The client's ZoneCompletion panel fills in from the above plus quests (see 4.4: there is no zone-completion message). |
| Achievements | Types 15 (a scripted object), 16 (lore journals), 82 (Secret Stash) and 53 (Map Maker) are now driven; 67 achievements had no driver before. |
| Tutorials | Entering a zone sends its "Welcome to ..." popup (59 zone tutorials) once per character; `Tutorials.send_tutorial/2` shows any other. |
| Cinematics | NF's six, as the scripting layer (F3) ported them (`BezgelorWorld.Cinematic`, `Scripts.*MapScript`). This work found the cause of the #30 stall (section 6) and the F3 rebuild contains the fix. |
| Admin | Lore, Zones and Tutorials tabs on the admin character page; read-only Lore and Zones tabs on the player's own page; GM chat commands. |

## 2. Evidence

### NexusForever

* `DatacubeManager` / `Datacube`: stores `(Type, Datacube, Progress)`, sends
  `ServerDatacubeUpdateList` at login and `ServerDatacubeUpdate` /
  `ServerDatacubeVolumeUpdate` on a pickup. `SimpleEntity.OnActivate` adds a
  datacube with `int.MaxValue` progress (and throws if the character has it
  already); `OnActivateCast` or-s in `1 << QuestChecklistIdx` for the creature's
  `DatacubeId` / `DatacubeVolumeId`. Nothing handles the Galactic Archive: the
  four messages are named, the tables are loaded, no code reads them. No
  achievement type reads datacubes.
* `ZoneMapManager` / `ZoneMap`: hex groups revealed within one hex of the
  player (rate limited to 10 units), `ServerZoneMap`, `MapComplete`
  achievement check. No zone completion.
* `AssetManager.GetTutorialIdForZone`: tutorial id by zone from a World
  database `tutorial` table (Type 29, TriggerId = zone id) that its
  repository does not ship. `ServerTutorial` is sent on a zone change.
* `Cinematic/*`: `CinematicBase` (actors, texts, cameras, keyframes,
  transitions), the six hardcoded cinematics, `CinematicManager` (a queue
  driven by `ClientCinematicState`), started from map scripts' `OnAddToMap`.

### The client (decompiled; `$XDG_DATA_HOME/bezgelor/re/ghidra`)

* **`ServerDatacubeUpdate` handler (0x1404a7b30):** looks the datacube up; for a
  *chronicle* (Datacube type 1, a tale) it compares the number of bits set in
  `progress` with the row's `unlockCount` and keeps it "in progress" until it
  is reached; every other datacube and every journal entry is complete as soon
  as the client has the row. Fires `DatacubeUpdated` and refreshes zone
  completion. The list message replaces the whole set.
* **A datacube of the other faction gives no prompt** (GitHub #2328). The client
  keeps one datacube list per faction, filled from `Datacube.datacubeFactionEnum`
  (0 both, 1 Exile, 2 Dominion; 0x1404a8d30), and reads the list of the player's
  own faction (0x1404a9b30: 166 Dominion, 167 Exile). When a unit's actions are
  set up, its "Datacube" action is offered only if that lookup finds the row
  (0x140479dd4), and `ServerDatacubeUpdate` for any other row is dropped. Every
  Ellevar datacube and tale is the Dominion's (131-145, 540, 549, 557), so an
  Exile sees the objects and can use none. In all 79 datacubes and 17 tales are
  the Exiles' alone, 80 and 15 the Dominion's alone.
* **`ServerGalacticArchiveUpdate` (0x14049a860 -> 0x140499a20):** bits 0-15 of
  `UnlockedFlags` are the article's entries by position, bit 31 the article.
  Newly set entry bits raise `GalacticArchiveEntryAdded` and the "new archive
  entry" tutorial (id 111); a newly set bit 31 raises `GalacticArchiveArticleAdded`;
  flags dropping to 0 raise `GalacticArchiveRefresh`. `ViewedFlags` is stored.
* **`ServerTutorial` (0x1403ef28c):** hands the id to the client's tutorial
  manager (0x140437a10).
* **Viewed tutorials never reach the server.** `GameLib.MarkTutorialViewed`
  (0x1406fd350) sets a bit in a local set and the manager then writes
  **`Tutorials.xml`** (0x140438f60). No client message carries it. (The Lua
  docs' "the server persists" is wrong.) `GetPendingTutorials` /
  `IsTutorialViewed` read the same local set.
* **Zone completion is pull-only.** `GameLib.GetZoneCompletion` (0x140704190)
  builds its table from the client's own stores against ZoneCompletion.tbl; the
  messages that change those stores raise `ZoneCompletionUpdated`
  (ServerPlayerEnteredWorld, ServerChallengeUpdate, ServerDatacubeUpdate*). There
  is no zone-completion message to send.
* **`ServerZoneMap` (0x01B4)** is a u32 id, a u32 byte count and that many
  bytes (the unpack allocates `count`).

### The Lua UI (`docs/community/lua-api`)

LoreWindow / GalacticArchive / ZoneCompletion / Tutorial (TutorialPrompts)
addons; `DatacubeLib`, `GalacticArchiveArticle`, `GameLib.GetZoneCompletion`
and the tutorial functions. The ZoneCompletion addon "does not register
ZoneCompletionUpdated": it re-reads on open and when the map zone changes.

### Tables (`tools/tbl_extractor`, 16 new data files)

* Datacube (765 rows: type 0 datacube 294, 1 tale 45, 2 journal entry 426),
  DatacubeVolume (401), ZoneCompletion (28 rows: (map zone, faction) goals),
  Creature2 (759 datacube / journal objects).
* ArchiveArticle (251), ArchiveEntry (796), ArchiveEntryUnlockRule (867),
  ArchiveLink, ArchiveCategory.
* Tutorial (298), TutorialPage (276); `zone_tutorials.json` (derived, 4.5).
* MapZone (490), MapZoneWorldJoin, MapZoneHexGroup (1,542),
  MapZoneHexGroupEntry (46,168).

Checks that fix the semantics: the Datacube table's own counts equal
ZoneCompletion's goals (Northern Wilds: 5 datacubes, 1 tale, 8 journal entries;
Deradune: 15 / 3 and 17 against 16 journals); every ArchiveEntryUnlockRule id
set matches one table (rule 2: 425 of 425 first ids are Quest2 ids; rule 1: 195
of 196 PathMission; rule 0: 224 of 230 Achievement); achievement types 15, 16
and 82 name Creature2 ids (the "Datacubes of Auroria" checklist is creatures
25461-25480).

## 3. Protocol

| Message | Dir | Where | Oracle |
|---|---|---|---|
| ServerDatacubeUpdateList 0x00E0 | S->C | login (tracker), after a revoke | yes |
| ServerDatacubeUpdate 0x00E1, ServerDatacubeVolumeUpdate 0x00E2 | S->C | a pickup, a grant | yes |
| ServerGalacticArchiveUpdate 0x0104 | S->C | login, an unlock, read | yes |
| ServerGalacticArchiveRefresh 0x0102 | S->C | (not sent; the zero flags do it) | yes |
| ClientGalacticArchiveViewed 0x0105 | C->S | `LoreHandler.ArchiveViewed` | reader test |
| ClientGalacticArchiveUnlock 0x0103 | C->S | refused and logged | reader test |
| ServerTutorial 0x0179 | S->C | zone entry, `Tutorials.send_tutorial/2` | yes |
| ServerZoneMap 0x01B4 | S->C | login, walking, reveal | yes |
| ClientActivateUnit 0x00B3 | C->S | `ActivateUnitHandler` (new) | reader test |
| Cinematic messages 0x0210-0x0232, 0x071D-0x0721 | both | F3 (`cinematic_packets.ex`, oracle-tested there) | yes |

`Packets.World.Fields` builds the fixed-layout lore messages from a field list;
each module has `schema/0`. (An earlier version of this work also rebuilt the
cinematic packets with it; the scripting layer's rewrite landed first and is
the one kept.)

## 4. Design

### 4.1 Datacubes (`BezgelorWorld.Lore.Datacubes`)

State: `{:datacube | :volume, id} => progress bits`, stored as NF's
`character_datacube` (kind 0 / 2). The object's `quest_checklist_idx` (sent in
ServerEntityCreate) is its part / entry. A **cast** activation (the objects with
Spell4 1817 "Activate", 456 of the 759 objects; 5 have other spells) sets bit `idx`; a **plain** activation (298 have no spell)
stores the whole word for a plain datacube and bit `idx` otherwise (NF stores
the whole word for everything and throws on a repeat). Repeats change
nothing. Completion is the client's rule (section 2, the `ServerDatacubeUpdate` handler). Grant / revoke for GM
and portal.

`ClientActivateUnit` is new (NF: `OnActivate`); `ClientActivateUnitCast`
(`OnActivateCast`) already existed for quests. Both reach lore through
`Zone.LoreHooks.activated/4`, within 40 units of a creature in the zone.

### 4.2 Galactic Archive (`Lore.Archive`)

Per article: unlocked and viewed flag words (section 2, the `ServerGalacticArchiveUpdate` handler). Entries open on any of
their rules: achievement completed (rule 0), path mission completed (1), quest
completed (2). Title rewards: an entry's on unlock, an article's with its
last entry. `ClientGalacticArchiveViewed` marks the article viewed and echoes
it. `ClientGalacticArchiveUnlock` is refused (no client function sends it).

### 4.3 Zone map (`Lore.ZoneMap`)

NF's algorithm: the player's hex (`BezgelorData.Lore.hex_of/1`, the client's
conversion), the groups with a hex within one reveal entirely, every 10 units
moved (`Zone.LoreHooks.moved/3`). `ServerZoneMap` carries `ceil(hexes / 8)`
bytes. The map zone comes from the WorldZone (or an ancestor) else the world
(MapZoneWorldJoin). Revealing every group publishes `{:map_complete, zone}`
for the Map Maker achievement.

### 4.4 Zone completion (`Lore.ZoneCompletion`)

The client computes it (pull-only, section 2). The server therefore sends the
inputs and keeps its own view for the portal and `!zonecompletion`: datacubes,
tales, journal entries exact, exploration from the map, quests approximate
(Quest2.worldZoneId; the client's episode/task split is in no table),
challenges a hook (`challenges_done` in the context) until the challenge
system exists. ZoneCompletion's title reward is 0 in all 28 rows.

In the Northern Wilds, NF's spawn data reaches 4 of 5 datacubes, the tale
and 7 of 8 journal entries (datacube 52's object is in Coldburrow Cavern, and
volume 316's entry belongs to another zone).

### 4.5 Tutorials (`Lore.Tutorials`, `BezgelorWorld.Tutorials`)

The 59 category 29 ("Zones") tutorials are titled "Welcome to <zone>"; the
zone mapping NF reads from a table it does not ship is rebuilt by matching
that name to WorldZone names (all zones of the name; "(Dominion)" / "(Exile)"
limits the faction). The progress engine sends the due ones on every zone
entry (the zone and its parents), once per character
(`character_tutorials`). The client decides whether to show one it has
viewed. Most of the rest are the client's own: the UI addons raise them as
windows open (`Event_ShowTutorial(GameLib.CodeEnumTutorial.AbilityWindow)`,
`General_Lore`, `CharacterPanel`, ...), `GameLib.GetPendingTutorials` is the
client's queue of ones waiting to show, and the popups of the New Player
Experience (movement, jump, camera, sprinting, interactive objects, quest
icons: Tutorial.tbl categories 0 and 1, with their `requiredLevel` and
`prerequisiteId`) come from the client's own UI and gameplay events, not the
server. The other server route is a quest script's LuaEvent
(`ServerQuestLuaEvent` 0x0359 with LuaEvent id 40 raises `ShowTutorial`), whose
quest-to-tutorial mapping is in no client table (it is server script data,
which the scripting layer F3 will hold). Other tutorials from the server:
`Tutorials.send_tutorial(character_id, id)` (F3 and GM). Portal "reset" forgets what the server sent; the player's client keeps
its own viewed list.

### 4.6 Cinematics

Not built here: the scripting layer (F3) ported NF's cinematics, their
`ClientCinematicState` queue and the intro map scripts
(`BezgelorWorld.Cinematic`, `Scripts.IntroCinematic`, `Handler.CinematicHandler`),
with the packet family rewritten from the client's layouts. This work's part is
the diagnosis of #30 (section 6) and the tutorial hook below. For scripts:
`BezgelorWorld.Tutorials.send_tutorial/2` shows a tutorial popup; a script
action plays a cinematic.

## 5. Architecture, reliability, observability

* Pure rules (`Lore.*`) apart from the
  processes; lore is a sub-state of the per-character progress tracker (one
  failure domain with achievements; a bad event is rescued and the tracker
  carries on), persisted as it happens with idempotent upserts, loaded again
  at login. Zone hooks only publish messages.
* Teleport / relog: the tracker survives a teleport; `send_initial` re-sends
  the sets.
* Logging: `[Lore]`, `[Tutorial]` tags (info for unlocks and
  sends, warning for refused or unknown ids, debug for packets).
  Telemetry: `[:bezgelor, :lore, :datacube | :archive_entry | :map_revealed |
  :archive_unlock_refused]`, `[:bezgelor, :tutorial, :sent]`.
* Performance: zone movement does one distance check; the tracker's hex lookup
  is nine map reads on a persistent_term index (the whole hex index builds
  in ~40 ms the first time).

## 6. GitHub #30: the loading-screen stall

**Cause (found, reproducible):** the first cinematic port's packet modules
named opcodes that are not in the opcode table (`:server_cinematic_actor`,
`:server_cinematic_transition`, `:server_cinematic_show_animate`,
`:server_cinematic_actor_attach`, `:server_cinematic_transition_duration_set`,
`:server_cinematic_visual_effect`). `Opcode.to_integer/1` raises for those, in
the connection, in the middle of the world-entry reply. The reply holds
ServerPlayerEnteredWorld, which is what drops the loading screen, and it is
last: the entity, the creatures and the first few cinematic packets went out,
then the connection failed, and the client sat on the loading screen with the
zone changed to 0 (the report's "zone 0" is a `ClientZoneChange` to zone 0, which a client
reports when the camera leaves the zone for a cinematic or while the world is
half loaded; a symptom, not verified as the cause of anything). The report's guess,
"creature types and positions don't fit worlds 1634 / 1537", was a real
problem too (the cinematic's actors are placed in the New Player Experience's
cryo bay, world 3460, so it cannot play in another world) but not the stall.

Also wrong in the port, found by the oracle layouts: a rotation quaternion
after an actor's and an effect's position (the client reads x, y, z), a 32-bit
text id (21 + 1 bits), the faction constants swapped (166 / 167) and the race
ids wrong (4 is Aurin, not Granok; 16 is Mordesh, not Draken).

**Fix:** the first port's packet modules are gone: F3's rewrite sends only
opcodes in the table with the client's layouts (oracle-tested), plays the
cinematic after ServerPlayerEnteredWorld, and handles ClientCinematicState.
New characters start in world 3460 (`BezgelorCore.Zone`), where the tutorial
cinematic belongs; worlds 1634 / 1537 (the old arkship tutorials, which NF has
no cinematic for) play none.

**Open (needs the client):** whether the NPE intro now plays without a stall
(checklist 7). The scripting layer's research notes say what to try if it does not.

## 7. Admin portal

Character page (`/admin/characters/:id`), tabs **Lore**, **Zones**,
**Tutorials** (`CharacterLoreComponent`); permission `characters.modify_lore`
(seeded for the Admin role). Datacube / volume search by id, title or zone,
Grant / Revoke; archive article search with per-entry Unlock and Forget
article; zone completion table (datacubes, tales, journals, quests, explored
%) with Reveal / Hide map; tutorials sent, unsent zone tutorials for the
faction, Send, Send again, Forget, Reset all. Online characters change
through the tracker (the client is told at once); offline ones' stored data is
edited. Audit log actions: `character.datacube_grant | datacube_revoke |
archive_unlock | archive_revoke | map_reveal | map_hide | tutorial_send |
tutorial_reset`. The player's own page (`/characters/:id`) has read-only Lore
and Zones tabs. 14 LiveView tests.

GM chat commands: `!datacube grant|volume|revoke|revokevolume|list`,
`!archive unlock|revoke|list`, `!map reveal|hide|info`, `!tutorial
send|reset|list`, `!zonecompletion` (cinematics: `!script cinematic <name>`).

## 8. Tests

* Oracle: `lore_packets_test` (datacube, archive, tutorial, zone map, activate).
* Pure: datacubes, archive, zone map, zone completion, tutorials, events (the
  engine), the portal view, GM commands, `BezgelorData.Lore`.
* Flow: zone instance + tracker (`zone_lore_test`, `tracker_lore_test`): a
  pickup counts toward zone completion and achievements; the DB store.
* End to end (`e2e/lore_session_test`): a journal pickup, a plain datacube,
  the welcome tutorial, the archive and its read echo, the zone map, a relog
  restoring all of it from the database.
* Portal: `character_lore_test`.

## 9. Open questions and not done

* **Scientist "Datacube Decryption" missions** (PathMission type 24, 17 rows,
  none in a starting zone) and Explorer missions are not driven: how the client
  displays their progress is unknown. The event feed has the datacube changes
  (`{:datacube_unlocked, change}` follow-ups) for when it is settled. Path
  mission completion does open archive entries (rule 1).
* The server never sees which tutorials a player viewed; the client does.
* Zone completion's quest split, and challenges (hook only).
* Datacube voice-over and the "plays a sound" part are client-side.
* Spawn data: NF's world database lacks some datacube objects (Coldburrow
  Cavern, instance maps); those cannot be collected.
* Cinematics other than NF's six (Cinematic.tbl has 104 rows) are the scripting
  layer's to add.

## 10. CLIENT TEST CHECKLIST

Tester is an Exile Warrior, level 3, Northern Wilds, near (4150, -724, -5383).
GM commands are on (`gm_commands_for_all`). `!teleport coordinates x y z`.

1. **Journal (cast pickup).** `!teleport coordinates 4065 -677 -5239` (Deployment
   Orders: Operation Snowfall). Right-click / F the glowing journal; a 2 s cast
   follows. Expect: the journal text window / alert, and in the Lore window
   (Interface menu -> Lore) a new journal. Report: no cast, no window, nothing in Lore.
2. **Datacube (plain pickup).** `!teleport coordinates 4149 -718 -5738`
   (Violent Tempest Stratospire, datacube 4); also 4093 -689 -5943 (Primal
   Disruptor, 5), 4092 -689 -5986 (Volatile Power, 6), 4300 -751 -5722 (Nexus
   Project, 825). Press F on the cube. Expect it listed in Lore -> Datacubes
   and its voice-over to play. Report whether F works or a cast starts instead
   (the server accepts both).
3. **Tale in two parts.** The "Adventure Awaits!" tale: part 1 at
   `4471 -701 -5189`, part 0 at `4365 -751 -5700`. After the first the Tale is
   "in progress" (1 of 2) in Lore -> Tales; after the second it is complete.
4. **Relog.** Log out and in: Lore still lists everything (the list is sent at
   login). `!datacube list` shows the counts.
5. **Zone completion.** Open the world map, the zone completion panel (the
   map's side panel) for the Northern Wilds: datacubes 4/5 at most, tale 1/1,
   journals up to 7/8 (NF's spawn data), and it should rise as you collect.
   `!zonecompletion` prints the server's view; compare. Report differences.
6. **Zone map.** `!map hide` then walk about: the fog-of-war map reveals as you
   go; `!map reveal` reveals the zone; revealing the whole Northern Wilds earns
   "Map Maker: Northern Wilds". `!map info` prints the percent.
7. **Cinematics (#30; the scripting layer's, listed here because this work found
   the cause).** `!script cinematic northern_wilds` plays the Granok drop pod
   arrival; a fresh character in the New Player Experience plays the 50 s cryo
   bay intro. The loading screen must drop in every case and the cinematic must
   end (the scripting layer's checklist has the detail).
8. **Tutorials.** `!tutorial reset`, then `!teleport coordinates` to leave the
   zone and back, or log in again: the "Welcome to the Northern Wilds"
   popup appears once. `!tutorial send 111` shows another popup (the archive
   one); a tutorial you have viewed before is skipped by the client (`/tutorials`
   in the client's menu to review or reset its own list).
9. **Galactic Archive.** `!archive unlock 3` (Skeech lore): the client shows a
   "new Galactic Archive entry" alert / tutorial; the archive (Lore window ->
   Galactic Archive) lists the article; opening it marks it read. Completing
   quest "Deadstar Annihilation" (3780) or the achievements named by
   `ArchiveEntryUnlockRule` do the same. Report: no alert, empty archive.
10. **Portal.** http://localhost:4000/admin -> Characters -> Tester: Lore,
    Zones, Tutorials tabs (grant a datacube while online: the client gets it at
    once). The player page (`/characters/:id`) shows Lore and Zones read-only.
11. **Achievements.** Collect all of an achievement's objects, e.g. an Exile
    zone's journals (type 16), and check the Achievements window; opening a
    Secret Stash or lockbox that has an achievement completes it.

Files: `apps/bezgelor_world/lib/bezgelor_world/lore/` (`datacubes`, `archive`,
`zone_map`, `zone_completion`, `tutorials`, `events`, `view`, `commands`),
`tutorials.ex`, `zone/lore_hooks.ex`, `handler/lore_handler.ex`;
`apps/bezgelor_protocol/lib/bezgelor_protocol/packets/world/{fields,lore_packets}.ex`,
`handler/activate_unit_handler.ex`; `apps/bezgelor_data/lib/bezgelor_data/lore.ex`;
`apps/bezgelor_db/lib/bezgelor_db/lore.ex`; migration
`20261011191500_create_character_lore`.
