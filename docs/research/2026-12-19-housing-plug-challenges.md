# Housing plug challenges, 2026-12-19

Twenty-eight housing plugs have a challenge (26 of them say so in their tooltip: "Place this plug to attempt the
... challenge"). This note
collects what the client tables say about them and what retail sources show of how each one was played,
for GitHub issue 1020 (housing plots and decor are inert), and what the server does with them.

## What the client tables give

* **34 Challenge rows** in WorldZone 1630 (Housing, the parent of Skymap 1136), each with
  `worldZoneIdRestriction` 1630 and a `triggerVolume2IdRestriction` (TriggerVolume2 is a server table the
  client does not have). 29 of them belong to 28 plugs: Blasted Landscape has two, 985 for the Dominion and
  987 for the Exiles. Three have a name and no plug (The Price of Clean Energy 1114, Eviction Day 1117,
  Exploding Jabbits 1137) and two have no name at all (741, 744).
* **Plug and challenge** name each other: the plug's tooltip (HousingPlugItem `localizedTextIdTooltip`)
  quotes the challenge's name in double quotes, and otherwise the challenge's `localizedTextIdLocation` is
  the plug's name ("Prospector Plot", "The Moonshiner Cabin"; the two Trench Battlefields, whose tooltips
  name no challenge, are linked this way).
* **The plug's units** are Creature2 rows whose description names the plug ("Housing - 1x2 Prospector Plug -
  Gold Nugget"), with their activation spell, cast time, range and the text of the cast bar.
* **Where they stand** is not in the client: every plug world (`worldIdPlug00..03`) uses the map
  `Map\HousingPlugs00`, one plug per 32 m cell, and its area files place only the plug's scenery (props).
  The units are server spawns. The captured world data and the Jabbithole spawn archive have none of them.

## Rules common to all of them

| Rule | Value | Source |
|---|---|---|
| Cooldown after a completion | 30 minutes; a failed attempt can be retried at once | Jabbithole comment on Intercept the Ikthians (Drop 6): "You can successfully complete it once every 30 minutes, and you may try again immediately if you fail." Aggronaut, 2014-06-11: "Most of the housing challenges can be completed every 30 minutes". |
| Reward | Reward-track points (100 for Intercept the Ikthians, 125 for This Ain't No Bathtub Hooch!), then the Bronze reward choice | Jabbithole comment (Intercept); the wiki page of the Hooch challenge (search summary); both recordings below end on "You reached the Bronze tier! Select your desired reward ..." |

## Recordings

### Gold Grab (963), Prospector Plot (283)

Recording: "WildStar Grab Gold Challenge From Prospector Plot FABkit", ZaFrostPet, 2014-08-22,
https://www.youtube.com/watch?v=K3SZCf8Tfbw (2:10). A second one: "WildStar - Challenge: The Gold Grab [HD]",
2014-02-09, https://www.youtube.com/watch?v=0xpbVjRAfcU.

* 0:00-0:02: the player uses the **Detonator** (Creature2 45594), at the foot of the waterfall on the river
  bank, beside the beached boat. The cast bar reads "Detonating Mining Charges" (its
  `localizedTextIdActivateSpellText` 420085, cast time 1,500 ms).
* 0:03: the challenge runs, **2:15** on the clock (2:14 at 0:03.5), 0/25.
* Throughout: red circular telegraphs cover the whole plot, many at once; one explodes somewhere every half
  second to a second. A player caught in one takes damage (2,500 at level 50) or deflects it.
* Where a charge exploded, a **Gold Nugget** (45591) lies on the ground. Walking over it picks it up: the
  count goes up by one (1/25 at 0:12 ... 8/25 at 0:33 ... 24/25 at 1:42).
* 1:43: "Gold Grab Complete!" with 0:33 left, then the Bronze reward choice.

The client gives the explosions whole. Spell4 44600 "Spell Dynamite Explosions" is a channel (cast method 1) of
10 s that pulses every 1,000 ms; each pulse runs four ProxyRandomExclusive rows (effect type 96) at 0, 300, 600 and
900 ms, each picking one of five explosions (44623 and 44626-44629; 44671-44675; 44676-44680; 44683-44687). An
explosion is a Multiphase spell (cast method 8) whose damage phase comes 2,000 ms after its start; its telegraph is
a circle of radius 3 m offset 2 to 12 m from the caster, one quarter of the plot for each row. It deals damage and
a 1,500 ms CCStateSet. The caster is the **Mine Spot** (45802), an invisible unit of faction 218. The Gold Nugget
(45591) has no activate spell: it is picked up by touch. Gold Grab's own `target` (798) names an unrelated target
group, so it says nothing about what counts. The plug world's cell (World 1924, `chunkBounds`) is 32 x 64 m, the
same as a 1x2 residence plot.

### This Ain't No Bathtub Hooch! (649), Moonshiner Cabin (261)

Recording: "How To - This Ain't No Bathtub Hooch! Challenge [Wildstar Housing - Moonshiner Cabin]",
NERF HOUSING!, 2014-07-12, https://www.youtube.com/watch?v=Muo5AfTNnHs (1:57).

* 0:07: the player jumps into the **vat of grapes**; the challenge starts with **1:00** on the clock
  (0:58 and 2/27 at 0:09). The wiki page: "started automatically by jumping on vat of grapes".
* 0:09-0:27: each jump in the vat counts one, to **20/27**.
* 0:30: the **Spigot** (39144, "Collect Juice", 1,000 ms) on the side of the vat: 21/27. The Datachron says
  "Collect the juice in a bucket!" (text 360816).
* 0:33: the **Collection Bucket** (48559, "Collecting Juice", 2,000 ms) under the spigot: 22/27; "Bring the
  Juice to the still!" (441820).
* 0:39: the **Still** (39158, "Filling the Still", spell 41309): 23/27; "Stoke the fire to keep it hot!" (441821).
* 0:45: the **Oven** (48562, the red tank left of the still, "Moderating the Heat", spell 46906), a bar on which
  F must be pressed in the marked segment: 24/27; "Release some pressure to prevent explosions!" (441846).
* 0:48: the **Pressure Gauge** (48563, the tank on the right, "Releasing Pressure", spell 46905), "Press and hold
  key": 25/27; "Stoke the fire to keep it hot!" again.
* 0:51: Oven: 26/27; "Add more juice to the still!" (441850). 0:54: Still: 27/27.
* 0:57: "This Ain't No Bathtub Hooch! Complete!" with about 0:10 left, then the Bronze reward choice.

The wiki page agrees: "jump on the grapes 20 times, use the spout on the vat, and then use the bucket beneath
it", then at the still "hold use, tap use rapidly, and hit use when cursor over highlighted segment of a bar",
"always starts with the tap rapidly type and then switches randomly between the 3 types"; one minute; 125 points.

The client has the units and the Datachron lines: the Spigot (39144, activate 1817, 1,000 ms, 5 m), the Collection
Bucket (48559, activate 1589, 2,000 ms, 3 m), the Still (39158, 41309 "Filling the Still CSI"), the Oven (48562,
46906 "Stoking the Fire CSI"), the Pressure Gauge (48563, 46905 "Releasing Pressure CSI") and an invisible marker
(49012) at the vat. Texts 360816 "Collect the juice in a bucket!", 441820 "Bring the Juice to the still!", 441821
"Stoke the fire to keep it hot!", 441846 "Release some pressure to prevent explosions!" and 441850 "Add more juice
to the still!" have three variants each (441855, 441968, 441977; 441848, 441969, 441972; 441856, 441974, 441975).
The vat itself is scenery: nothing in the client counts a jump.

### Other recordings

Frames of these public recordings were read one to six times a second around each event. Times are video times.

| Challenge | Recording | Start | Clock, goal | What counts |
|---|---|---|---|---|
| When Cubigs Fly (990) | NERF HOUSING!, 2014-08-05, https://www.youtube.com/watch?v=dU24UPi9FA0 | Use the Cubig Feeder (45419) and pass its prompt "Click the key at the precise times" (two F marks per sweep, six presses) | 1:39, 25 | Touching Cubigs in the air while bouncing off the Bigpig by the feeder; most +1, three +3 (the Golden Cubig, 50295, inferred). Complete with 0:35 left. |
| That's the Spirit! (636) | NERF HOUSING!, 2014-08-12, https://www.youtube.com/watch?v=NpK5tG5wovs | Use the Spirit Zapper (37881) by the pit; banner "Use the Spirit Zapper to drag Spirits into active Spirit Trappers... for Science!" | 3:00, 20 | A Spirit of the Darned dragged by a 6 s "Spirit Zapper" channel, the player walking, into a glowing Spirit Trapper; the trapper then goes dark ("You cannot do that yet"). |
| Heart and Souls (742) | NERF HOUSING!, 2014-08-06, https://www.youtube.com/watch?v=rDHjOxNnYDQ (interface hidden) | Not seen | Not seen, 8 | A headstone raises a ghost asking for one item (plushie, bones, pistols, letter, skull); digging the orange patches turns up an item or a hostile Lost Granok or Lost Draken; the right item gets a thank-you line, a wrong one a refusal. Eight thanks. |
| Grounding the Storm (743) | NERF HOUSING!, 2014-07-14, https://www.youtube.com/watch?v=osghgJl9pi8 | Use the Electrostatic Container (42307, "Discharge Electrostatic Container") | 2:00, no count | Hint: "The container will overload upon receiving 6 consecutive lightning strikes." Red wedge telegraphs precede each strike; a discharge opens a "Rapidly tap key" prompt. The first attempt failed after 23 s ("You failed to protect the Electrostatic Container!", the player thrown off the platform, Retry); the second completed at 0:00. |
| Cracking the Code (632) | NERF HOUSING!, 2014-07-12, https://www.youtube.com/watch?v=SIztgg0o1S8 | Not seen | 1:40, 20 | A hint box names one of four objects at a time, never the same twice: the Decryption Machine (37741, a memory panel, "Memorize and repeat the pattern shown.", +3), the Curious Power Module (37742, a two-mark timing bar, +2), the Eldan Fragments (37740, "Press and hold key", +1), the Ancient Eldan Statue (37743, "Rapidly tap key", +1). |
| Rider on the Storm (631) | Watch WildStar, 2014-06-16, https://www.youtube.com/watch?v=qLDiqZi7sx8 | Walk into the foot of the tornado on foot (mounted, it only lifted the player briefly) | 1:00 (inferred), 18 | Crystals touched in the air, no key; the player can fall back into the funnel and be lifted again. Complete with about 0:15 left. On cooldown the tornado still lifts the player. |
| Ice Anomalies (747) | ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=5H5yGgSwv_Y | Use the Anomaly Scanner (42370, "Scanning") | 1:00 (inferred), 10 | Small white lights (Ice Anomaly, 42327) appear one at a time over the ice; running into one bursts it. Stepping off the ice turned the tracker into a red 10 s countdown. |
| Shiny Vind Chase (740) | ZaFrostPet, 2014-06-30, https://www.youtube.com/watch?v=N8713RV_bZI, and NERF HOUSING!, 2014-07-26, https://www.youtube.com/watch?v=upEZfzBTcio | Use the Celebratory Incense (42280, "Inhaling"), which puts Disorient on the player; hint "Inhaling the festive incense reveals the presence of shiny vind and makes you feel disoriented and light-headed." | 1:15 (inferred), 15 | Shiny Vind (42278) scattered over the party grounds, at and above the ground; touching one gathers it. |
| Steamglider Flurry (989) | NERF HOUSING!, 2014-07-21, https://www.youtube.com/watch?v=WhhWBydbf00 | Not seen (the run is edited in) | 3:00 (inferred), 40 in July 2014 | Ivory Gliders flying round the tower in packs of three, shot with "Rocket Barrage" (1.5 s) from the tower top; its splash counts several at once. |

Two recordings titled as challenges of the Strain Maw (Give 'Em the Boot) and the Large Spiderland (Eggbeater)
show no run. The first shows the Maw (62586) dealing periodic damage, "Touch of the Maw", to a player standing on
it; the second shows the spider Anachronondax (39823). No recording was found for Medic!, Dump Diving, Intercept the
Ikthians, Stomping Grounds, Tower Defender, Evasive Maneuvers, Blasted Landscape Onslaught!, Climbing the Pyre,
Super Brawl!, Ice-Shaper's Prize or Squirg Run.

Common to the recordings: the challenge tracker shows the clock and the count ("-/-" when there is none); a run ends
"Complete!" with "Loot Rewards" and "On Cooldown", or "Failed!" with a reason and "Retry"; the Codex lists the
unclaimed reward with a countdown of about 30 minutes; the plug's scenery keeps working while the challenge is on
cooldown.

## Player descriptions of the others (Jabbithole comments, archived)

| Challenge | Plug | Time | What the players wrote |
|---|---|---|---|
| When Cubigs Fly (990) | Cubig Feeder (141) | 1:39 | Activate the glowing Cubig Feeder by pressing F at the right moment six times; a large bouncing Bigpig spawns; touching it launches the player among floating spinning Cubigs in four tiers, a Golden Cubig at the top; each Cubig 1 point, the Golden one 3. |
| Medic! (1073) | Medical Station (181) | 1:40, 1:55 from Drop 3 | Lightly and Seriously Wounded Patients: tap F rapidly; Critically Wounded: hit F at the precise time; five beds; the patients respawn. |
| Dump Diving (739) | Garbage Dump (345) | 3:49 | Usable objects on the pile give an F-timing interaction; success throws the player back and a Slime Covered Treasure spawns at the player's feet (bigger the higher the object: 10 treasures at the chimney on top, 2 at the pipe at the bottom); kill it and loot the treasures; a failure spawns a Stinky Canimid that drops treasures too. |
| Heart and Souls (742) | Spooky Graveyard (348) | 4:59 | Use the main glowing tombstone; the lesser tombstones become usable; each brings a spirit asking for an item; tap the Loosely Packed Dirt to reveal items until its item appears, or a Lost Draken spawns whose kill gives the item. |
| Intercept the Ikthians (745) | Flying Saucer (357) | 1:30 | Roans, Cubigs and Jabbits keep appearing; Ikthian ships beam them up; jump through the beam above an animal: a Jabbit takes one interception, a Cubig two, a Roan three; the player must be in the air; mounts allowed. |
| Eggbeater (681) | The Webbed Wood (271) | | Anachronondax lays Tainted Eggs (they do not count and spawn an enemy) and Spider Eggs (they count); she must not die first; she can be kited across the plot. |
| Grounding the Storm (743) | Weather Control Station (349) | 2:00 | Use the central pillar (the Electrostatic Container) before it is struck six times: a press-and-hold interaction; otherwise the player is knocked off. |
| Evasive Maneuvers (974) | Protostar Hazard Training Course (375) | | Hostile telegraphs in a rectangle with two small squares at its ends; six hits or more fail it (launch; the client's count is now 7). |
| Steamglider Flurry (989) | Anti-Air Defense Tower (193) | | A rocket launcher aimed by its telegraph; the large gliders take seven or eight rockets (launch; the client's count is now 30, it was 40). |

The other challenges have only their objective text in these sources.

## What the server does

The rules and numbers are in docs/design/designed-values.md, Housing.

* A housing challenge belongs to its plug (the link above) and its area is the plot the plug stands on
  (`Housing.PlugChallenges`, `Zone.HousingPlugs`). It is unlocked when the player walks onto that plot, starts
  there, and fails 10 s after the player leaves it. Entering a residence unlocks none of them. A challenge with
  no plug is unlocked nowhere.
* The plug's units are spawned on the plot when the plug is finished, and removed with it. Their offsets from the
  plug cell's centre are read from the plug's scenery and the recordings.
* Gold Grab and This Ain't No Bathtub Hooch! are played as the recordings show. The other challenges are
  unlocked on their plots, but their units are not placed yet, so they cannot be played.

## Tested in the client (2026-12-19)

* Walking onto each of four 1x1 plots (Cubig Feeder, Whirlwind, Weather Control Station, Bone Pit) unlocked its
  own challenge and no other; entering the residence unlocked none.
* Gold Grab and This Ain't No Bathtub Hooch! were played to completion, the latter in 55 of its 60 seconds.

## Known differences and open questions

* The four explosions of a Gold Grab pulse go off together: the server does not yet apply a ProxyRandomExclusive
  row's `delayTime` (0, 300, 600 and 900 ms), which spreads them over the second in the client data.
* The unit offsets are read from the scenery and checked in the client for the Detonator, the vat, the Spigot and
  the Collection Bucket. The Still stands at the fireplace's door; the Oven and the Pressure Gauge stand on the
  tanks on its left and right as the recording shows them (0:45, 0:48), with east +x and north -z (the client's
  WorldZones named East, West, North and South lie that way); at 0:48 the selected Oven's ring lies at its tank's
  foot on the deck, so the units stand on the deck. In the recording the player points the mouse at a
  tank or the door (the cursor becomes the cog) to use it. The use key acts on the selected unit while it is in
  reach, and the Oven's and the Gauge's uses reach 10 m (the Still's 3 m, Spell4 41309), so a player who used the
  Oven and then presses the key at the door uses the Oven again; a test in the client showed exactly that. A
  use out of turn counts nothing and has the Datachron say the awaited step again. The still, the oven and the gauge
  are invisible units in the client data (InvisibleMan), so they show only the cog and the selection ring, no
  outline, as in the recording.
* The recording shows each Datachron line in a box on screen as well as in the chat. What drew the box is not
  known; here the lines are in the chat, with the unit to use as the line's unit.
* An unlocked challenge only enters the client's challenge log: the client shows no alert for it, and its tracker
  lists a housing challenge only while it runs (the Gold Grab recording lists none before the Detonator is used).
* The Moonshiner Cabin is drawn only at facing 2 (world 1906). Its other facings name world 1700, whose cell in
  `HousingPlugs00` holds only an under-construction sign and a build animation, so the server places its units at
  facing 2 only.
* The Detonator's activation has prerequisite 9670 (type 149, "State" in the semantic registry, equal to 0),
  which the server does not evaluate; the client offers its F key on our server all the same.
* What Gold Grab's explosions do to a player (damage and a 1.5 s crowd control in the client data) is not yet
  checked against the recording's numbers.

## Sources

* Jabbithole (archived copies): the challenge pages of 20 of the 27 and the plug pages of 25 plugs.
* The WildStar wiki page of This Ain't No Bathtub Hooch! (wildstaronline.fandom.com), through a search
  engine's summary: the site refuses automated reads.
* Living in WildStar (livinginwildstar.com): objectives and Bronze counts, which match the client.
* Aggronaut, "Super Grape Stomper", 2014-06-11: cooldown and the Moonshiner rewards.
* The recordings named above.
* The client tables: Challenge, HousingPlugItem, World (`chunkBounds`, `plugAverageHeight`), WorldSocket,
  Creature2, Spell4, Spell4Effects, SpellPhase, TelegraphDamage and the localized texts.
