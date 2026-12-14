# Quest objectives, communicator and early quest chains (2026-10-10)

Follow-up to `2026-10-10-quests.md` (the NexusForever quest port). The goal
was to make the early zones' quest chains completable: detect the objective
types NexusForever (NF) leaves alone, run communicator calls the way the
client does, and check which early quests now work start to finish.

## What the starting zones need

I surveyed the 843 quests whose `Quest2.worldZoneId` belongs to a starting
zone: Northern Wilds 35, Algoroc 13, Celestion 248, Ellevar 37, Deradune 483,
Everstar Grove 1414, Levian Bay 1304/4593 and Crimson Isle 622. That's 1223
objectives:

| Type | Count | Data | State before | State now |
|---|---|---|---|---|
| SucceedCSI 12 | 225 | creature | done (activation) | done |
| ActivateEntity 5 | 218 | creature, or 0 + TargetGroup, or 0 + map marker | creature only | all three shapes |
| EnterArea 22 | 120 | trigger volume (map files) | no | map marker (design) |
| VirtualCollect 32 | 110 | VirtualItem | no | TargetGroup activate/kill (design) |
| KillTargetGroups 8 | 91 | TargetGroup | type-1 groups only | groups of groups too |
| KillCreature 2 | 75 | creature | done | done |
| ActivateTargetGroupChecklist 14 | 73 | TargetGroup | done | done |
| TalkTo 3 | 65 | creature | done | also by TargetGroup |
| Unknown31 31 | 51 | ? (text empty) | no | no |
| EnterZone 17 | 50 | WorldZone | leaf zone only | zone and its parents |
| SpellSuccess 11/35/36 | 29 | Spell4 | no | Caster execution |
| ObtainSchematic 38, CraftSchematic 33 | 48 | tradeskill | no | no |
| CollectItem 4 | 22 | Item2 | no | bag count, drops (design) |
| CompleteEvent 25 | 21 | public event | no | no |
| ActivateTargetGroup 23 | 13 | TargetGroup | done | done |
| Unknown10 10 | 8 | TargetGroup of objects | no | on activation |
| CompleteQuest 24 | 8 | Quest2 | no | yes |
| TalkToTargetGroup 18 | 7 | TargetGroup | done | done |
| GatheResource 21 | 3 | creature | no | on activation or kill |

There are no timed quests (`maxTimeAllowedMS`) in the starting zones, so quest
timers stay unported.

## Rules and their basis

All of these live in `BezgelorWorld.Quest.ObjectiveRules` (matching) and
`BezgelorWorld.Zone.PlayerQuests` (events).

- **The TargetGroup on the objective (`targetGroupIdRewardPane`) names its
  creatures when `data` doesn't.**
  - In the client's quest-target marker matcher (0x140550c50), every type
    other than the kill/talk/activate-by-data ones matches only "unit in
    targetGroupIdRewardPane", and ignores `data` for ActivateEntity.
  - Of the 89 data-0 ActivateEntity objectives with a TargetGroup, 27 groups
    are activatable objects and 62 are creatures (kill, escort, talk). So
    activation, a kill and an interaction all count.
  - Where the objective text names a creature, it's in the group (42 of 54;
    the others name the quest giver).
  - When `data` equals the TargetGroup (QuestObjective 4880, 4282), it is a
    TargetGroup id: neither 2143 nor 890 is a Creature2.
- **TargetGroup type 11 is a group of groups.** We expand it recursively. NF
  caches only type 1, so for example "Securing the Area" (3797, TargetGroup
  1177) could never progress before.
- **VirtualCollect** progresses when the player activates or kills a creature
  of its TargetGroup.
  - 108 of 110 such objectives have a TargetGroup. 47 groups are activatable
    objects (49 of them use spell 1817 "Generic Quest Spell – Instant
    Activate"), 52 are monsters, 9 are mixed.
  - Virtual items are only a name and an icon (VirtualItem.tbl), so nothing
    goes into the inventory.
  - No spell or table references vitem 206 or 363 beyond that.
- **Map-marker objectives.** EnterArea `data` is a trigger volume id ("TEST
  Trigger Volume Obj Type" is objective 6652's text). Trigger volumes live in
  the map files, which we don't have, and the client sends nothing when it
  enters one. EnterArea and the data-0, no-TargetGroup ActivateEntity
  objectives ("Follow the power cables...", "Investigate ship wreckage") are
  done when the player is inside one of the objective's
  `worldLocationsIdIndicator` WorldLocation2 markers:
  - horizontal distance ≤ max(radius, 15);
  - vertical distance ≤ maxVerticalDistance, or max(radius, 20) when it's 0.

  This is a design choice. Most marker radii are 1, a point on the map. The
  check runs on every move and costs nothing for players with no such
  objective: the list is cached until the quest log changes. Objectives
  without a marker (6 with text, 23 empty or "Invisible") can't be detected.
- **EnterZone** credits the reported zone and its WorldZone parents. Being in a
  sub-zone is being in the parent. NF only ever credits the map grid's zone.
- **SpellSuccess (11/13/35/36)** advances on a cast of `data` that executes
  (Caster now emits `{:spell_success, spell4, hit}`). If the objective has a
  TargetGroup, a unit the cast hit must be in it.
- **QuestAdvanceObjective (spell effect 0x2A)** advances that QuestObjective by
  `dataBits02` (251 rows; NF has no handler).
- **CompleteQuest (24)** advances when the named quest is Completed, or on
  accept if that quest is already Completed.
- **CollectItem (4)** progress is the item's count in the bags. It's recounted
  on accept, on quest drops and rewards, after inventory handler moves and
  deletes, and after `!item add`. It can go down while the quest is Accepted.
  - Only 2 of the 22 starting-zone ones are real quest drops, and both name
    their source in the TargetGroup: Loftite Crystal 13120 for 3777, Chompy
    23428 for 5474. The others are gathering, salvage or tradeskill.
  - **Drop rule (design):** no table or NF data says what drops quest items.
    Each kill of a creature in the objective's TargetGroup drops one item
    (reason Loot) while the objective is short.
  - **Turn-in takes the collected items (design).** NF doesn't.
- **Hidden objectives nothing drives** (hidden flag, data 0, no TargetGroup,
  no marker; e.g. 13391 in "Contact with Thayd") complete with the quest's
  other objectives, like optional ones. Otherwise the quest could never be
  turned in.
- **Prerequisites.** The server now evaluates Prerequisite types QuestState
  (6), Level (1), Race (2), Class (3) and OtherPrerequisite (11), as NF does.
  "The Tower" (3667) carries Prerequisite 3560, "3486 not Completed", and was
  refused before. Still unhandled: TradeSkillProfession 19, InSubZone 26,
  Path 52, QuestObjective 68, and others.

## Communicator (client decomp)

- **The client runs most calls itself.**
  - It plays only rows with **Flags & 1** when the server sends
    ServerCommunicatorMessage (0x0757: id 15 bits, CheckConditions 1 bit;
    handler 0x14043b7b0 drops other rows).
  - It indexes the other rows itself, by WorldZone, level, reputation and
    quests, and re-checks them on zone change, level up and every
    ServerQuestStateChange.
- **When a call delivers a quest:**
  - The client marks the quest Mentioned and sends ClientCommunicatorAction
    (0x0360: QuestId 15, Engaged 1). It sends Engaged 0 later if the offer
    stops being valid.
  - Accepting from the call sends ClientQuestAccept with no item and no quest
    giver nearby.
- **Server side** (`BezgelorWorld.Quest.Communicator`):
  - ClientCommunicatorAction sets Mentioned (sent back as a state change,
    stored) or forgets it.
  - A Mentioned quest, or one a delivering call offers to the player, can be
    accepted without a giver.
  - Abandoning a quest that a call delivers puts it back to Mentioned (NF
    QuestAbandon).
  - Server-started calls (Flags & 1) are sent on ClientZoneChange into the
    row's WorldZone (or a sub-zone), when the row's conditions and the
    delivered quest's prerequisites hold. Example: 7057, "Reporting for Duty"
    in Northern Wilds while the quest is unknown.
  - Only calls that deliver a quest are sent this way. Message-only ones would
    repeat at every zone entry. Rows with no WorldZone (2081, 2082) need
    script events we don't have.
  - The condition check follows the client's (0x14043d3d0). NF's Meets
    compares MinLevel with MaxLevel and treats quest state 0 as a real state;
    neither is copied.
- **Quest giver and turn-in markers** ("!", "?", minimap) are computed entirely
  by the client from Creature2 questIdGiven/questIdReceive and the quest
  states it was sent (0x1405a8d40). No server packet is involved, so they
  follow our ServerQuestInit/StateChange.
- **Objective target markers** (0x1405a92c0) only show for objectives with
  QuestObjective Flags & 0x80.

## Calls that wait on an objective, and quests offered only after a call (2026-10-20)

The owner's report: after `/c quest prep 5960` (character 4, Dominion level 6,
Levian Bay) the Caretaker (26071) offered "Unlocking Knowledge" (5861) but not
"Skeech Incursion" (5960), before and after a relog. 5960 carries Prerequisite
9138 (type 68, "objective 0 of 5959 complete"). That prerequisite is not what
hides it. Client 1.7.8.16042:

- **Type 68 reads Completed quests correctly.** The prerequisite's function
  (0x14049f460) asks FUN_1405510d0(quest, index). That returns 1 at once when
  the manager's state for the quest (FUN_1405fbc40) is 3. The state comes, in
  order, from:
  - the active map at manager +0x8 (record at node +0x28, state at record
    +0x8; an Accepted quest reads as 2 once every non-optional objective has
    its bit in the completion mask at record +0x44);
  - the completed set at +0x70 (3);
  - the inactive map at +0x28 (its state);
  - otherwise 0.
  Only an Accepted or Achieved quest uses the mask (`record+0x44 & (4 << i)`).
  An unknown quest, or an index at or past the objective count (quest +0x10),
  gives 0.
- **Where the client gets that state.**
  - ServerQuestInit (handler 0x1405fb350) puts every entry of the completed
    list in the completed set. A non-repeatable quest, or one completed today,
    goes through FUN_1405fbdc0(…, 3). A repeatable one done on an earlier day
    is inserted directly (FUN_1405a96f0), so it reads as 3 too.
  - The inactive list goes through FUN_1405fbdc0 with its state. States 4-7
    land in the +0x28 map, and also in +0x48 when Quest2 flag 0x4 is set.
  - The active list fills the records, and their mask comes from the packet's
    Flags.
  - ServerQuestStateChange (0x1405fb670) calls FUN_1405fbdc0 with the new
    state. Case 3 removes the record and adds the quest to the completed set.
  - ServerQuestObjectiveUpdate (0x1405fb830) updates the record
    (0x1406115a0).
  - So for 5959 Completed, we send it in the completed list at login and as
    state 3 after prep (`QuestLog.mark_completed/3`). Both read as 3, and
    type 68 holds.
- **What hides 5960 is Quest2 flag 0x400.**
  - The giver's quest list (0x1405a8d40) runs the availability check
    FUN_140552550 with mask 0xffffdfff. Bit 9 of that mask fails a quest with
    flag 0x400 (reason 0xb) unless one of two things holds:
    - FUN_140552fd0 finds the quest in the inactive map (Botched, Mentioned,
      Abandoned, Ignored);
    - it is Completed with flag 0x20 or a repeat period.
  - For such a quest the list shows neither a marker nor a dialog.
  - 5960's flags are 0x40C.
- **The Mention comes from a call.**
  - CommunicatorMessages 2624 (creature 26071, `quest00` 5959, `state00` 5)
    delivers 5960.
  - `state` is not a QuestState. The client's quest condition (0x14043d870)
    reads it as follows:
    - 5-10: objective `state - 5` is complete.
    - 14-19: objective `state - 14` is not complete.
    - Both of these hold only while the quest is in the active map.
    - 11: the quest can be taken. 12: Accepted or Achieved. 13: Achieved or
      Completed.
    - Anything else is compared with the state. Mentioned, Abandoned and
      Ignored read as 0.
  - So 2624 rings only while 5959 is in progress with objective 0 done.
  - The client re-checks a quest's calls on every ServerQuestStateChange and
    ServerQuestObjectiveUpdate for it (0x14043b4e0).
  - A call that is shown Mentions its quest. 0x1405fca00 sets state 5 and
    sends ClientCommunicatorAction (0x0360).
  - After every QuestInit and state change, FUN_1405fccb0 withdraws a Mention
    whose quest fails the availability check (mask 0xfffffdff, which includes
    the prerequisite). 9138 holds once 5959 is Completed, so the Mention
    stays.
- **Why prep lost it.**
  - Prep sends 5959 Accepted, Achieved, Completed with no objective updates.
    The mask is never set, so 2624 never rang.
  - Once 5959 is Completed the condition is false for good. A relog cannot
    bring the call back.
  - Bots got 5960 because the server accepts a quest when its giver is in
    view. It has no flag-0x400 check.
- **Our side, before this change.** `Communicator.meets?/2` compared every
  `state` with the QuestState. That is wrong for 1,026 of the 2,528 quest
  conditions in CommunicatorMessages (values 5-19).

What changed:

- `Communicator.quest_condition?/3` is the client's condition, and `meets?/2`
  uses it.
- `/c quest prep` counts as heard the calls that a skipped step of the chain
  would have rung (`Communicator.in_progress_deliveries/3` and
  `PlayerQuests.mention_missed_calls/3`).
  - Each step is checked: Accepted, each objective done in turn, Achieved
    (`QuestLog.progress_views/2`).
  - The quest a call delivers is Mentioned as a ClientCommunicatorAction would
    make it. It is stored and sent as ServerQuestStateChange 5 at once, and a
    relog sends it in ServerQuestInit's inactive list.
  - A second prep mends a chain prepped earlier.
  - Prep of 5960 now Mentions 5867 (call 2678, while 5857 is in progress)
    and 5960.
- `Info.needs_mention?/1` gives flag 0x400 a name. `ClientActivation` (the
  model of what a real client can talk to) offers such a quest only once it
  is inactive (Mentioned, Botched or Ignored).

In levels 1-15 (`Sweep.Scope`, 817 quests):

- 12 are gated by type 68: 5960, 6624, 6625, 6819, 6984, 6989, 3304, 6485,
  5920, 4761, 4955, 5671.
- 2 are gated by type 43, which also reads FUN_1405510d0 (0x14049f3d0): 6957,
  6964.
- None are gated by types 22, 23 or 33-36, which read the same record's
  progress.
- 128 carry flag 0x400, and 126 of them have a Creature2 giver. Of those 126:
  - 13 are delivered by a call that waits on a quest in progress, which prep
    skipped: 3886, 8855, 8856, 5597, 5604, 5867, 5960, 6624, 5520, 6647, 4961,
    9151, 9150.
  - 109 are delivered only by calls whose condition holds once the quest
    they wait on is finished, or before it is taken. The client rings those
    itself, on the state changes prep sends or on a zone change.
  - 4 have no call at all: 8944, 7016, 3618, 3664. No client giver can offer
    them until something else makes them inactive. Open question 5, and the
    next section.

## Flag-0x400 quests that no call delivers (2026-10-21)

Could anything but a call make 8944, 7016, 3618 or 3664 Mentioned? Client
1.7.8.16042:

- **One function sets the client's quest state.** FUN_1405fbdc0(manager,
  quest, state) is that function. States 4-7 go into the inactive map at
  manager +0x28, the map FUN_140552fd0 reads for bit 9 of the giver check.
  It has five direct callers, and no pointer to it or to FUN_1405fca00 is
  stored anywhere in the image:
  - ServerQuestInit (0x1405fb350): 0x1405fb40a for the completed list (state
    3); 0x1405fb472 and 0x1405fb548 for the other lists, with the state from
    the packet.
  - ServerQuestStateChange (0x1405fb670): 0x1405fb6e2, with the state from
    the packet.
  - FUN_1405fca00: 0x1405fca87, always state 5, which then sends
    ClientCommunicatorAction (0x0360). Two places call it. One is the
    communicator, when it shows a call whose quest the client does not have
    (0x14043c225, after FUN_1405fbc40 returns 0). The other is the
    withdrawal FUN_1405fccb0 (0x1405fccfc, Engaged 0).
- **Nothing else does it on the client.** 114 functions load the quest
  manager (DAT_140c65b80), and none of them calls another state writer.
  - ClientQuestSetIgnore (0x035e, FUN_1405fcad0) and ClientQuestSetTracked
    (0x0364, FUN_1405fcb80) only send a packet.
  - Using an item, reading a datacube or lore entry, a path mission, turning
    in another quest, and entering a zone or a trigger volume all reach the
    client's quest state only through what the server sends:
    ServerQuestStateChange, or the next ServerQuestInit.
  - So a quest that no call delivers is Mentioned only if the server says so.
- **The giver's list keeps bit 9.** It passes 0xffffdfff (0x1405a8e2e,
  0x1405a8f4f), and so do the other callers of FUN_140552550 that pass a
  constant, except two kinds:
  - 0xfffffdff: the withdrawal, which drops the bit for the prerequisite.
  - 0xffffddfc: three callers (0x140636f84, 0x140764814, 0x1407650a6). Each
    first compares the quest's level with the player's level plus a
    constant. They are not the giver's dialog.

What the data and the archives say about each quest:

- **8944 "Ability Training 101"** (Exile, Northern Wilds). The giver is the
  M.A.C. 54658 at Settler's Reach. A second receiver, 54659, stands at
  Tremor Ridge in Algoroc.
  - Its three siblings each have a call:
    - 9018, Everstar Grove: call 5110, with InSubZone 1414;
    - 9034, Levian Bay: call 5130;
    - 9166, Crimson Isle: call 5417 (WorldZone 622, the quest not yet taken,
      level 4).
  - Its text says the coach "has contacted you". Jabbithole's page for it
    says "Started by: Call in Northern Wilds" (web.archive.org snapshot
    20260207154511 of jabbithole.com/quests/ability-training-101-8944, last
    seen in "winter beta").
  - So retail delivered it with a call. Our client's CommunicatorMessages
    has none. ID 5109 is missing, between 5108 and 5110 (9018's call), which
    fits a Northern Wilds row that was removed (a guess).
  - Without the row, neither the client nor a server-started
    ServerCommunicatorMessage can ring it: the handler (0x14043b7b0) plays
    only rows the client has.
  - The server rings the call itself: `designed_calls.json` holds a record
    modelled on 5417 (Northern Wilds, level 4, the quest not yet taken, Exile)
    and the server sends ServerQuestStateChange Mentioned (a guess; the owner
    may remove it).
  - Update 2026-12-12 (issue 986): the designed call is taken out. The quest
    was off before launch:
    - Jabbithole last saw it in the winter beta;
    - the beta patch of April 2014 moved the purchase of abilities from the
      trainers to the Action Set Builder (Ten Ton Hammer, "WildStar Burst:
      UI 2.0 Patch Analysis", 2014-04-09); the M.A.C.s are trainers
      ("Mechanized Ability Coach", interaction type 0x2A);
    - the final client gives the quest, its three siblings and their four
      M.A.C.s Prerequisite 6232 (Level < 1);
    - a recording of an Exile in Northern Wilds three weeks after launch
      (AyinMaiden, "Exiled Aurin Esper Gameplay" 4 to 6, 2014-06-26) reaches
      level 4 beside Settler's Reach and buys abilities in the Action Set
      Builder; in levels 3 to 6 the calls come from Scientist Pristan,
      Commander Durek, Deadeye Brightland and the Exile Rescue Pilot, none
      from the M.A.C.;
    - a 2016 guide to every quest of Northern Wilds (CutenessDoom,
      "Wildstar Tutorial - Northern Wilds - Quests (Exile)", 26 quests) does
      not list it.
    `designed_calls.json` lists it under `retired`: a player who holds it
    from 1.2.1 or 1.2.2 hands it in at the M.A.C.
- **7016, 3618 and 3664 have no text.** Their titles (293353, 109614,
  113256) and every other text id they carry have no string in the client's
  en-US language file. Jabbithole has no page for them.
  - 7016 is given by Agent Lex 24627 ("comm call Quest Giver") in Eastern
    Deradune. Its sibling 7015, "Your Service is Required", has text and is
    delivered by call 3266 (after 5515).
  - 3618 and 3664 are given by Agent Lex 11921 at Leviathan's Rest. The
    quests around them have no text either: the chain 3616, 3617, 3618, the
    prerequisite 3504, and the exclusive alternatives 3665 and 3615.
  - Most likely cut content that retail never offered (a guess).
- **No other table delivers any of the four.** We searched every integer
  field that names a quest in the client's tables: no Item2
  `quest2IdActivation`, no Quest2 field of another quest, no datacube,
  challenge, path mission or public event.

So we have no evidence that retail's server Mentioned any of the four. Nothing
is built for them. They are recorded as guesses in
[designed-values.md](../design/designed-values.md) ("Flag-0x400 quests that no
call delivers"). The server still lets a player accept one whose giver is in
view, as bots do; a real client can't ask for it.
`test/quest/communicator_calls_test.exs` checks that no row delivers them and
that `ClientActivation` lists none of them until it is Mentioned.

## Other changes

- CollectableUnit (entity type 8) uses the creature entity model (NF
  CollectableUnitEntityModel; oracle-tested whole and cut short). Object-only
  spawns of that type now spawn with the world. In Northern Wilds that's the
  23 Exile Supply Crates "Scattered Supplies" needs. Before this they didn't
  exist.
- CommunicatorMessages.tbl was extracted to `CommunicatorMessages.json`
  (sparse) and loaded as `:communicator_messages`.
- Quest rows can now be stored as `mentioned` and `ignored` (string column, so
  no migration).

## Tests

- `test/quest/objective_types_test.exs` (zone instance, oracle on every
  packet) covers:
  - Scattered Supplies;
  - The Tower, including its refusal after 3486;
  - Empowered Tower: a kill before the sequential step doesn't count; the
    marker; Crystal Guardian kills;
  - data-0 TargetGroup rescue (3668) and data = TargetGroup (3781);
  - EnterZone parents;
  - server calls, Mentioned/accept/withdraw;
  - CompleteQuest;
  - SpellSuccess with a type-11 TargetGroup;
  - QuestAdvanceObjective;
  - the undriven hidden objective (3673);
  - Securing the Area kills (group of groups).
- `test/quest/collect_item_test.exs` (database): fragments drop from crystals,
  count in the bags, stop at 8, and are taken at turn-in.
- `test/quest/quest_world_data_test.exs`: Northern Wilds spawns its 23 crates.
- Oracle: ServerCommunicatorMessage, QuestStateChange Mentioned, EntityCreate
  CollectableUnit.
- e2e (`test/e2e/client_session_test.exs`, "Scattered Supplies over the wire"):
  ClientZoneChange → call 7057, ClientCommunicatorAction → Mentioned, accept,
  six real crate spawns activated, turn in.
  - World entry now allows 90 s, because every packet is oracle-checked.
  - After rebasing onto main, all 9 e2e tests pass. Earlier, under heavy
    machine load (load average ~25), the older ones timed out waiting behind
    the oracle.

## Open questions (need the client)

1. **Do map markers match the real trigger volumes?** "Follow the power cables"
   completes anywhere within 96 units of WorldLocation2 7807. Check that it
   completes about where the cables end.
2. **The quest-giver call.** Does the client show call 7057 on entering a
   Northern Wilds zone, and does accepting from it work? Look for "Reporting
   for Duty" in the Datachron or as a missed call.
3. **ActivateTargetGroupChecklist progress.** We send a count. The client may
   expect a bitmask of the spawns' `quest_checklist_idx`. Watch the "Burn Skeech
   Huts" tracker in Fiery Distraction: 1/3, 2/3, 3/3 is fine.
4. **The Crystal Guardians.** They are tank-difficulty creatures (difficulty 4)
   for a level 3 quest. Frostbite (11924, the other half of the group) has no
   spawns in the NexusForever world data.
5. **Flag-0x400 quests that no call delivers.** 8944, 7016, 3618 and 3664 have
   a giver and Quest2 flag 0x400, and no CommunicatorMessages row delivers
   them. A real client's giver shows nothing for them (see "Calls that wait on
   an objective"). Partly answered in "Flag-0x400 quests that no call
   delivers": only a call, ServerQuestStateChange or ServerQuestInit can
   Mention a quest. 8944 came from a Northern Wilds call of the winter beta
   that our client lacks, and was off by launch (see 8944 above); the other
   three have no text and look cut. Still to check with the
   client: the M.A.C. at Settler's Reach (54658) and Agent Lex (11921, 24627)
   should show nothing for them.

## CLIENT TEST CHECKLIST

Restart the server first: a new data file (CommunicatorMessages) is loaded,
and Northern Wilds now spawns the supply crates. Test as Exile Warrior
"Tester" in Northern Wilds. Positions are x y z for
`!tele coordinates x y z`. Report `[Quest]` log lines and any "Unhandled
network message" in the client log.

**1. Scattered Supplies (3741). Giver and receiver: Commander Durek (11066).**

- Go to Durek with `!tele coordinates 4339 -751 -5679`. He offers "Scattered
  Supplies"; accept it.
- Exile Supply Crates are scattered east and north of him: (4327, -735,
  -5504), (4387, -742, -5518), (4437, -744, -5495), (4464, -747, -5492) and
  more. Expect them to be visible and usable: about a 2 s cast, then the
  tracker counts 1/6 ... 6/6. Report whether the crate disappears or stays.
- Back at Durek, turn it in: expect experience and credits, and the quest
  completes.

**2. The Tower (3667) → Empowered Tower (3486). Needs Reporting for Duty
completed.**

- Deadeye Brightland (11063) at (4185.6, -722.7, -5695.5) offers "The Tower".
  Use the Master Control Panel (11194) at (4146.6, -722.0, -5729.9): the
  objective completes. Turn it in at the panel.
- The panel then offers "Empowered Tower". Walk north along the power cables.
  Within about 96 units of (4109, -683, -5881), "Follow the power cables"
  completes. **Note where it triggered.**
- Then kill 5 Crystal Guardians (11925) around (4026–4199, -695, -5830 to
  -5919). Each kill counts 1/5. (Kills before the cables don't count: the
  step is sequential.) Turn in at the panel.

**3. Securing the Area (3797). Needs Empowered Tower completed.**

- From Durek (see 1). Kill 8 Rootbrute Grimspores or yetis near Settler's
  Reach, or the yetis near the crash site. Each kill counts 1/8; this never
  progressed before (group of groups). Turn in at Durek.

**4. Communicator.**

- With a character that doesn't have "Reporting for Duty" yet, cross into
  another Northern Wilds zone (e.g. from the Landing Site to the crash site).
  Expect an incoming call from Commander Durek offering it. Accept from the
  call with no NPC near. Report whether the call shows, and the
  `communicator call 7057` log line.
- Abandon "Reporting for Duty": it should come back as a missed call in the
  Datachron or quest log, where it can be accepted again.

**5. Fiery Distraction (3886), optional.** From Durek. Grab a torch (13630)
near (4560, -731, -5670) and burn 3 Skeech Huts (13623) around (4622–4796,
-725, -5625 to -5738). Report what the checklist tracker shows after each hut
(open question 3).
