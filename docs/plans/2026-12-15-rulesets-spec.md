# Rulesets: the OctoWoW challenges as a Bezgelor module (2026-12-15)

Status: **design settled.** Built in six stages, issues #2309 to #2314. It covers eleven of the twelve challenges on OctoWoW's page (read 2026-12-15); Brewmaster is
left out. It assumes the module framework (`docs/plans/2026-12-14-modules-design.md`, issues #2252 to #2255) and builds on
PR #894. Code and client data were **read, not run**, at `origin/main` on 2026-12-15.

## 0. The answer in one page

* **All eleven can be built.** Eight carry over almost unchanged. Three need a WildStar version: Boaring Adventure (our
  boars only cover levels 5 to 18 and 45), Way of the Samurai (katanas exist, for Warriors only), and War Mode
  (open-world player combat doesn't exist here yet).
* **One module holds everything:** `bezgelor_mod_rulesets`. Fellowships and their summon are part of it, because a fellowship is how
  you play Together Forever (2.10).
* **PR #894 is the base.** Its building blocks and rules interface move into the module; the places it touches in core
  become general hooks that any module can use.
* **Core needs one new kind of hook and a short list of changes** (section 3). The new kind is a **check**: a hook that may refuse an
  action and say why (equip, trade, group, mail, market, runes).
* **Players opt in per character**, at level 3 or lower, with `/c ruleset <name> confirm`. Rulesets combine.
* **They're called Rulesets** (settled by Kaihanga, 2026-12-15), not challenges, because WildStar already has Challenges (the timed zone objectives).
* **No player investment is ever invalidated** (settled by Kaihanga, 2026-12-15). Falling, leaving or a server change can end a
  ruleset, but never takes away the character, its levels, its items or rewards already earned.
* **Level cap is 50**, so OctoWoW's level 60 becomes 50 and its 58 becomes 48.

| Ruleset | OctoWoW rule | Fit here | Stage |
|---|---|---|---|
| Hardcore | One life | Direct; #894 has most of it | 1 |
| Slow & Steady | Half kill XP, 5% XP lost on death | Direct | 1 |
| Exhaustion | No rested XP | Direct; the weapon skill half has no counterpart | 1 |
| Vagrant | Grey and white gear, unenchanted | Direct; "unenchanted" means no runes | 1 |
| Lunatic | No XP, stay level 1 | Direct; new milestone rewards | 1 |
| Trial of Heroism | Kill XP only from enemies 3+ levels above | Direct | 2 |
| Boaring Adventure | XP only from boars | Adapted: a list of beasts | 2 |
| Way of the Samurai | Katanas only | Adapted: Warrior only | 2 |
| Traveling Craftsman | Self-crafted gear only | Direct, once items record their crafter | 3 |
| Together Forever | XP only with the whole fellowship near | Direct; the summon needs new core calls | 4 |
| War Mode | Always open to player combat | Adapted; starts with a client test | 5 |

## 1. Rules every ruleset shares

### 1.1 Joining, finishing, leaving

* `/c ruleset` lists the rulesets offered and this character's. `/c ruleset <name>` explains one. `/c ruleset <name> confirm` joins it.
* **Joining window:** level 3 or lower (a setting), alive, and not in a group with someone the ruleset would keep apart. Lunatic
  needs level 1.
* **Gear at joining:** a gear ruleset refuses to start while forbidden gear is worn, and lists it. Items the character was
  created with are allowed until replaced.
* **Finishing:** reaching the ruleset's finish level (50, or 48 for Trial of Heroism) completes it. Gear and XP limits lift and the
  final reward is paid. Hardcore and War Mode carry on at 50; Lunatic never finishes.
* **Leaving early** (settled by Kaihanga, 2026-12-15): allowed and final, with `/c ruleset <name> leave confirm`. The character plays on
  as normal, keeps rewards already earned, and can't rejoin or earn the rest.
* **Leaving Hardcore** is recorded as "left", not "fell". It's refused in combat and takes effect after 10 minutes, so nobody can
  quit to dodge a death; a death in those 10 minutes is still a fall. **War Mode's** one-time switch-off is the same thing.

### 1.2 Combining

Every rule of every active ruleset applies. XP rates multiply; for checks, the first refusal wins.

| Combination | Result |
|---|---|
| Lunatic with Slow & Steady, Exhaustion, Trial of Heroism, Boaring Adventure or Together Forever | Refused: those rulesets are about earning XP |
| Trial of Heroism and Boaring Adventure | Allowed: the kill must satisfy both |
| Samurai and Vagrant | Allowed: white katanas exist at levels 12, 19, 46 and 50 only, so joining shows a warning |
| Samurai and Craftsman | Allowed: katana schematics exist |
| Vagrant and Craftsman | Allowed: only white or grey crafted gear counts |
| Boaring, Exhaustion and Slow & Steady together | Extra reward at 50, as on OctoWoW |
| Hardcore with anything | Allowed |

### 1.3 Rewards

* Rewards must already be in the client. Titles are granted directly; items come by system mail.
* Every reward is recorded before it's granted, with a unique key per character, ruleset and reward, so a retry or a repeated
  level-up can't pay twice.
* **Titles** should be ones nothing else awards. The eight below have no source in the achievement, path, settler,
  archive, zone completion and entitlement tables or the title-granting spells. Quest rewards and older unused content
  weren't searched.

| Title (id) | Proposed for |
|---|---|
| The Dauntless (78) | Hardcore, level 50 alive |
| The Grinder (178) | Slow & Steady, level 50 |
| The Scrappy (50) | Vagrant, level 50 |
| The Epic (164) | Trial of Heroism, level 48 |
| Blade-Wind (251) | Way of the Samurai, level 50 |
| The Builder (14) | Traveling Craftsman, level 50 |
| Warbringer (276) | War Mode, level 50 |
| G-Hunter (374) | Spare: its meaning is unknown |

* **Mounts and pets** that fit: Warpig (22123), Warpig (Savage) (44168), and the pets Warpiglet (73764) and Moss-Covered Snoglug
  (53788). None is in our store catalogue. Whether a player can get them elsewhere wasn't checked.

## 2. The rulesets

XP sources below are the ones core reports on each award: `kill`, `quest`, `explore`, `event` (public events), `match`
(battlegrounds and arenas), `gm` and `other`. No ruleset ever changes a GM grant.

### 2.1 Hardcore

| | |
|---|---|
| **OctoWoW** | One life. On death you may move to the normal world. Mail, trade and group only within 5 levels. No auction house or dungeon finder. 'Immortal' at 60; a title by level reached if you fall |
| **Here** | One life. Trade, group and valuable mail only with other Hardcore characters within 5 levels (a setting). No auction house, Commodities Exchange or group finder |
| **Doesn't count as death** | Battlegrounds, arenas, duels, the Stuck option and GM kills, as in #894 |
| **After death** | Hardcore ends and the character **plays on as a normal one**, keeping everything (settled). It gets the usual death window, in place, with a line saying the run is over. The fall is recorded: level, place, killer |
| **Rewards** | #894's item every ten levels; The Dauntless at 50 |
| **If you fall** | No fallen title: only one or two unused titles would fit six level bands. The fall goes on the portal's Hardcore page with the level reached |
| **Needs** | `player_death`, `may_interact` |

A GM can restore a run lost to a server fault (`/c death restore`, from #894). If the module fails during a death, the death
is treated as an ordinary death: a fault must never end a run.

### 2.2 Slow & Steady

| | |
|---|---|
| **OctoWoW** | Kill XP at half. Lose 5% of the current level's XP on death, except in PvP |
| **Here** | `kill` XP x0.5; other sources unchanged. A death costs 5% of the XP the whole level takes, never below the level's start |
| **Doesn't count** | Deaths to players, in matches, in duels, by Stuck or by a GM |
| **Rewards** | Small gifts at 10, 20, 30 and 40; The Grinder and the Moss-Covered Snoglug at 50 |
| **Needs** | `xp_award`, `player_death` |

The client has no message that lowers XP: the bar shows the loss at the next login (noted in #894). The chat line states the
amount.

### 2.3 Exhaustion

| | |
|---|---|
| **OctoWoW** | No rested XP. Double weapon skill rate. No reward |
| **Here** | No rested bonus, and the rested pool stays empty so the client doesn't show one |
| **Dropped** | Weapon skills: WildStar has none |
| **Rewards** | None, except in the three-ruleset combination (2.7) |
| **Needs** | `xp_award` with its new `rested` field; `rest_accrual` |

Both are needed. The rested pool fills while logged out and inside a house, so blocking only the bonus would leave a full
rested bar that does nothing.

### 2.4 Vagrant

| | |
|---|---|
| **OctoWoW** | Only unenchanted grey or white gear until 60 |
| **Here** | Only item quality 1 or 2 until 50, with no runes: installing runes is refused, and an item with runes can't be worn |
| **Exempt** | Bags, gathering tools, costumes |
| **Rewards** | The Scrappy and a mount at 50 |
| **Needs** | `may_equip`, `may_install_rune` |

The client data has white weapons for all six classes and white chest armor in all three weights across most levels from 10
to 50. Whether enough of them drop or are sold on our server wasn't checked; stage 1 includes that count.

### 2.5 Lunatic

| | |
|---|---|
| **OctoWoW** | No XP, level 1 forever. Titles for exploring every zone, 100 quests, 10,000 honorable kills, Exalted with a faction, and an arena trinket |
| **Here** | All XP is zero. Milestones: explore every open-world zone, complete 100 quests, reach the top reputation with one faction, and a player-kill count (a setting) |
| **Dropped** | The arena trinket: no counterpart |
| **Rewards** | One per milestone. Slacker (369) fits, though a spell also grants it; the rest are pets and decor |
| **Needs** | `xp_award`; quest, exploration and reputation events |

986 of 5,194 quests ask for level 1 or lower, counting both factions and some test entries, so 100 looks reachable but tight
per faction. **Check first:** that a level 1 character can finish the tutorial and reach the open world.

### 2.6 Trial of Heroism

| | |
|---|---|
| **OctoWoW** | Below 58, only kills of enemies 3+ levels above you give XP. Exploration and battleground XP are off |
| **Here** | Below 48: a `kill` pays only if the creature is at least 3 levels above the character's real level. `explore` and `match` pay nothing |
| **Quest XP** | Kept (settled by Kaihanga, 2026-12-15): handing in a quest pays its XP as normal. Creatures killed **for** a quest follow the same kill rule: under 3 levels above, they count for the quest but pay no XP |
| **In a group** | Each member is judged by their own level |
| **Level-scaled instances** | Kills don't count while the character's level is being adjusted |
| **Rewards** | The Epic at 48. With Hardcore, an extra gift at 10, 20, 30, 40 and 48 |
| **Needs** | `xp_award` with the creature's level |

Our kill formula already pays 10% more per level above, up to +4, so kills at +3 and +4 pay 30% and 40% extra.

### 2.7 Boaring Adventure

| | |
|---|---|
| **OctoWoW** | XP only from boars |
| **Here** | From level 6, XP only from kills of listed beasts. Below 6, XP is normal |
| **Rewards** | The Warpig mount at 50. With Exhaustion and Slow & Steady, also the Savage Warpig and the Warpiglet pet |
| **Needs** | `xp_award` with the creature id; a list of creature ids kept as data |

**Boars alone can't work.** A kill pays nothing at 4 or more levels below you. Our boars (Cuboars and Warpigs) are placed at
levels 5 to 18 and 45, which leaves nothing from 22 to 41. The table counts placed creatures within 3 levels of each player level
from 6 to 49:

| Continent (each counted with the shared level 50 world) | Beasts | Levels with nothing to hunt |
|---|---|---|
| World 22 (Auroria and others) | Boars, Pumeras, Razortails | None |
| World 51 | Canimids, Chompacabras, Buzzbings (best of eleven families tried) | 34 to 37 |

**Settled by Kaihanga, 2026-12-15:** each faction gets its own list, and the second also counts
Pumeras, which fill 34 to 37: world 51 has no hunting at all at those levels, because both factions go to Wilderrun (on world 22),
where Pumeras are placed at 34 to 38. Players
see the list as **"boar-adjacent wildlife"**. Quests pay no XP from level 6, as on OctoWoW.

**It's a long grind.** A standard creature of your level pays about 1% of a level, so 6 to 50 takes roughly 4,400 kills, and
about double with Slow & Steady.

### 2.8 Way of the Samurai

| | |
|---|---|
| **OctoWoW** | Four classes; katana-style swords, thrown weapons and profession tools only |
| **Here** | **Warrior only.** Until 50, the main weapon must be a katana. Gathering tools are exempt. The starting sword is allowed until the first katana |
| **Why Warrior only** | Each WildStar class uses one weapon type, and only Warriors use swords |
| **Rewards** | Blade-Wind at 50 |
| **Needs** | `may_equip`; a list of item ids kept as data |

19 weapons in the client data have Katana in the name. They use ten models, shared by 169 of the 1,311 greatswords, and that
list of 169 is the rule. By level they run from 6 to 29, then 42 to 50 (70 have no stated level), so levels 30 to 41 may mean
carrying an old sword. How many can be obtained wasn't checked, and the models need a look to confirm they read as katanas.

### 2.9 Traveling Craftsman

| | |
|---|---|
| **OctoWoW** | Until 60, only gear you crafted yourself; fishing poles excluded |
| **Here** | Until 50, only gear whose recorded crafter is this character |
| **With Together Forever** | Gear crafted by a fellowship member who also has this ruleset counts |
| **Exempt** | Gathering tools, bags, costumes, starting gear |
| **Rewards** | Gifts at 20 and 40; The Builder at 50 |
| **Needs** | `may_equip`; the `crafted_by` field on items (3.4) |

Schematics exist for weapons, all three armor weights, shields, implants, gadgets, support systems and weapon attachments, at
levels 4 to 38 and 50. None asks for 39 to 49, so gear made at 38 has to last. One character can't make every slot; the empty
slots are part of the ruleset.

### 2.10 Together Forever

| | |
|---|---|
| **OctoWoW** | Up to 5 characters, formed before level 2. XP from kills and battlegrounds only with every member near. Shares some rulesets. The Ring of Friendship summons all members to you; 24-hour cooldown, 1 hour at 60 |
| **Here** | The same, formed within the joining window. `kill` and `match` XP pays only when every member is online, alive, in the same place and within 100 m |
| **Shared rulesets** | War Mode, Slow & Steady, Exhaustion, Boaring Adventure, Trial of Heroism. The invite names them, and accepting joins them |
| **Rewards** | The summon; its cooldown drops from 24 hours to 1 at level 50 |
| **Needs** | `xp_award` with who is near; `whereabouts`, `relocate`, `ask` and `may_enter` (3.6) |

100 m is the range core already uses for shared kill credit, so "near" means the same thing everywhere. In a battleground, being
in the same match counts as near.

**The fellowship**

* A character has at most one. All members have Together Forever and are the same faction. The limit of 5 is a setting.
* `/c fellowship invite <name>` and `/c fellowship accept`, within the joining window only. `/c fellowship` lists members, where each
  one is, and when your summon is ready.
* **Leaving** ends that character's Together Forever, as leaving any ruleset does. The others carry on. If the founder leaves, the
  longest-standing member takes over. A deleted character counts as having left.
* **A member who stops playing** would block everyone's XP. The founder can remove someone who has been offline for 14 days (a
  setting).
* **A member who falls in Hardcore** stays in the fellowship, because the character plays on. Fellowship members may always group
  together, whatever Hardcore's grouping rule says; trade and mail limits still apply between them.

**The summon**

1. `/c fellowship summon` calls every other member who is online; `/c fellowship summon <name>` calls one.
2. Each gets a message with the caller's name and zone, and answers `/c fellowship accept` or `decline` within 60 seconds. Nobody is
   ever moved without accepting.
3. On accept, the checks below run again, then the member is moved to the caller.
4. The cooldown belongs to the caller. It starts when the first member arrives and covers everyone who accepts in the same 60
   seconds. A summon that moves nobody costs nothing.

| Refused when | Applies to |
|---|---|
| Dead, in combat, or already being teleported | Caller and member |
| In a dungeon, adventure, raid, battleground, arena, warplot or housing plot | Caller and member |
| The member couldn't enter that place on their own (level, quest or faction) | Member |

Each refusal says why, and one member's refusal doesn't stop the others.

**The Ring of Friendship** comes later, if at all. The server lists no message for summoning a player, so version one is the chat
command. An item that runs the same command needs an `item_used` event and an existing client item to stand in for the ring, which
hasn't been looked for.

### 2.11 War Mode

| | |
|---|---|
| **OctoWoW** | Always PvP-flagged; may be switched off once, for good. +15% XP on quests and kills outside dungeons, +20% in battlegrounds, XP for open-world player kills, bonus honor and reputation |
| **Here** | Always flagged; `/c ruleset war off confirm` ends it for good. +15% `quest` and `kill` XP outside instances, +20% `match` XP, +20% Prestige until 50 |
| **Who can fight** | Two War Mode characters of opposite factions, anywhere outside sanctuaries. **Nobody else can be attacked** |
| **Player-kill XP** | Worth one standard creature of the victim's level. The same victim pays once an hour; a victim 4 or more levels below pays nothing |
| **Dropped** | Battleground reputation: no counterpart found |
| **Rewards** | A gift every ten levels; Warbringer at 50 |
| **Needs** | `player_combat`, the PvP flag (#1974), `pvp_kill` outside matches |

**This is the uncertain one.** Today the server always tells clients that a player's PvP flag is off, and the client's PvP button
has no handler (#1974). #894 has the server rule for who may fight, but nobody has checked that the client lets you target
the other faction outside a battleground. That test runs early, right after 1.2.4
ships (settled); if it fails, War Mode stops there.

## 3. Changes needed in core

Each is general: any module could use it. Every call site costs one lookup when no module uses the hook, as the modules
design requires. Adding hooks is a minor version, so this is hook API 1.1.

### 3.1 A new kind of hook: checks

The modules design has filters, events and contributions. None can say "no, and here's why". A **check** returns `:ok` or
`{:deny, text}`; checks run in priority order and the first refusal wins. They follow the rules for filters: the caller's
process, no database, a time limit, errors counted. If a check fails, core carries on **as if it said `:ok`**.

| Check | Asked when | Call site | Used by |
|---|---|---|---|
| `may_equip` | An item is about to be worn, including a swap out of the bag | `ItemMoveHandler.move` | Vagrant, Craftsman, Samurai |
| `may_install_rune` | A rune is about to be installed | `Runecrafting.install` | Vagrant |
| `may_interact` | Trade, group, valuable mail, market, group finder; with the other character when there is one | `Trade.Server`, `Group.Core`, `Mail`, `Marketplace.Access`, the matching queue | Hardcore |

#894 already has working changes at every one of these places except the rune and group finder ones. Any other way an item can
become worn, such as a direct grant, has to be found and covered too.

### 3.2 `xp_award` carries more

Today `grant_xp/3` gets an amount and a reason. `%XpAward{}` needs:

| Field | Why |
|---|---|
| `source` | `kill`, `quest`, `explore`, `event`, `match`, `gm`, `other`: modules shouldn't know the client's reason numbers |
| `creature_id`, `creature_level` | Trial of Heroism, Boaring Adventure. Known in `grant_kill_experience` (`zone/instance.ex`), not passed on today |
| `level`, `level_adjusted` | The character's real level, and whether an instance is scaling it |
| `place` | Open world, instance or match: War Mode |
| `near` | Character ids sharing the place within 100 m: Together Forever. Built only if a module asks for it |
| `rested` | `true` by default; a filter may set `false`: Exhaustion |

### 3.3 Death, rest and player combat

| Hook | Kind | Call site | What it does |
|---|---|---|---|
| `player_death` | filter | `Zone.DeathHooks.died` | Gets the level, place, killer and whether it was Stuck, a duel or a GM. May set `xp_loss` (a share of the level) and a chat line |
| `rest_accrual` | filter | Character select (time offline) and the housing rest tick | May return 0 |
| `player_combat` | filter | When a player's combat unit is built | May mark the unit open to player combat, with its side. The fight itself reads the mark, so no module runs per hit |
| `pvp_kill` | event | Exists for battlegrounds (`zone/pvp_hooks.ex`) | Also sent for open-world kills |

Core carries out the XP loss; #894's `lose_xp/2` moves over as it is. Its logout after a Hardcore death and its block at character
select aren't needed any more.

### 3.4 Items record who crafted them

* Add `crafted_by` (a character id, empty by default) to inventory items, set by **both** crafting paths.
* **Today** a crafter's name is stored only on circuit-crafted items, and only when a certain crafting bonus applies. A name can
  also change, so it can't carry this rule.
* It has to survive every move that copies an item's fields: mail, the guild bank and the auction house each copy them by hand.
  A test should craft an item, send it through all three and check the field.
* Older items have no crafter and don't count.

### 3.5 Events

`character_level_up`, `player_login` and `creature_killed` are in the modules design. Lunatic also needs `quest_completed`,
`zone_explored` and `reputation_changed`, delivered from the existing progress feed.

### 3.6 Module API

The summon needs four calls, all useful to other modules:

| Call | What it does | Notes |
|---|---|---|
| `Api.whereabouts/1` | Where a character is: world, zone, position, kind of place, level, faction, and whether it's dead, in combat or teleporting | Reads what the zone and connection already hold |
| `Api.relocate/3` | Moves a character, or returns why not | `Teleport.teleport_to` runs inside the player's own connection, so this sends that connection a message. `Instances.Admin.teleport_into/3` and `Housing.Admin.teleport_into/2` already do this |
| `Api.ask/4` | Asks a player a question and waits for accept, decline or a timeout | By chat in version one |
| `Api.may_enter/2` | Says whether a character could enter a place, without moving it | **The riskiest change.** These rules are spread over portals, `Instances.destination/2` and `Teleport`. They have to move behind one function that real entry also uses, or the two will drift apart |

Also new:

* `Api.mail_reward/3`: items or credits by system mail, with the module as the source and a key that prevents paying twice.
* `character_deleted` event: the module closes that character's runs.

### 3.7 The PvP flag (War Mode only)

Handle `ClientPvpToggleFlags`, send the real flag when a player appears, and send changes to everyone in view. What the client
expects back isn't known, so this starts as research on #1974.

### 3.8 Portal and announcements

* The module design's admin page and player module list cover most of it. New: a public page per ruleset with who finished and, for
  Hardcore, who fell and at what level.
* **Only characters whose player said yes are listed** (settled by Kaihanga, 2026-12-15). The game asks on joining a ruleset; the
  answer can be changed later with `/c ruleset public on` or `off`, and turning it off removes past entries too.
* In-game announcements go only to characters in that ruleset: a welcome when someone joins, and a Hardcore fall with the
  character's level, place and killer.
* `/c ruleset <name> top` shows the leaderboard, with the same characters as the public page.
* Later, not part of the six stages: a chat channel per ruleset, and Field Kit buttons for the commands.

## 4. The module

### 4.1 Shape

```elixir
defmodule BezgelorMod.Rulesets do
  use Bezgelor.Module,
    id: :rulesets,
    name: "Rulesets",
    version: "1.0.0",
    hook_api: "~> 1.1",
    summary: "Opt-in rulesets for new characters: Hardcore, Slow & Steady and more"

  @impl true
  def hooks do
    [
      filter: [xp_award: 40, player_death: 50, rest_accrual: 50, player_combat: 50],
      check: [may_equip: 50, may_install_rune: 50, may_interact: 50],
      event: [:player_login, :player_logout, :character_level_up, :character_deleted,
              :quest_completed, :zone_explored, :reputation_changed, :pvp_kill]
    ]
  end

  @impl true
  def commands, do: [{"ruleset", BezgelorMod.Rulesets.Command, permission: :player}]
end
```

Each ruleset is data plus, where needed, a small rules module, as in #894:

```elixir
slow_and_steady: [
  name: "Slow & Steady",
  xp: %{kill: 0.5},
  death_xp_loss: 0.05,
  finish_level: 50,
  rewards: %{50 => [{:title, 178}, {:items, [{53788, 1}]}]}
],
trial_of_heroism: [
  name: "Trial of Heroism",
  xp: %{explore: 0.0, match: 0.0},
  finish_level: 48,
  rules: BezgelorMod.Rulesets.Rules.TrialOfHeroism,
  rewards: %{48 => [{:title, 164}]}
]
```

```elixir
defmodule BezgelorMod.Rulesets.Rules.TrialOfHeroism do
  use BezgelorMod.Rulesets.Rules

  @impl true
  def xp(%XpAward{source: :kill, level_adjusted: true} = a, _run), do: %{a | amount: 0}
  def xp(%XpAward{source: :kill} = a, _run) when a.creature_level < a.level + 3, do: %{a | amount: 0}
  def xp(a, _run), do: a
end
```

### 4.2 Data

In the module's own Postgres schema, `mod_rulesets`:

```
runs(id, character_id, ruleset, state, joined_at, joined_level, ended_at, data JSONB)
                                          -- state: active, finished, fallen, left; UNIQUE (character_id, ruleset)
rewards(run_id, key, status, granted_at)  -- UNIQUE (run_id, key): pays once
milestones(run_id, key, progress)         -- Lunatic
pvp_kills(killer_id, victim_id, at)       -- the hourly limit
fellowships(id, founder_id, created_at)
members(fellowship_id, character_id, joined_at)  -- UNIQUE (character_id)
summons(id, fellowship_id, caller_id, target_id, outcome, at)  -- the cooldown and the record
```

* A character's active rulesets are loaded into memory before it enters the world; hooks read only that. If loading fails, entry is
  refused with a message, because playing without the rules could ruin a run.
* Open summon requests live in memory only. A restart loses them, which costs a player at most 60 seconds.
* A fall is written to the database **before** the player is told, so a crash or a pulled cable can't undo it.

### 4.3 Settings

Per world, from the portal: each ruleset offered or not, joining level, the Hardcore level range, XP shares,
Lunatic milestones, the player-kill limit, fellowship size, summon cooldowns and reward lists. These are the module's normal settings. #894's `GAME_MODES`
environment variable goes away.

**Taking a ruleset off offer** stops new characters joining; current runs keep their rules. **Disabling the module** suspends every
rule, and the admin page warns how many runs that affects.

## 5. What happens to PR #894

| Part of #894 | Goes to |
|---|---|
| Rulesets as building blocks, the rules interface, `/c mode`, rewards | The module, with the command renamed `/c ruleset` |
| Changes in equip, trade, group, mail and market | Core checks (3.1) |
| Death handling and XP loss | Core, behind `player_death` (3.3) |
| Lockout after a Hardcore death, return to character select | Dropped: the character plays on as normal |
| Who may fight whom | Core, behind `player_combat` (3.3) |
| Four new columns on `characters` | The module's `runs` table |
| `GAME_MODES` | Removed; a portal setting |

**#894 doesn't merge as it is** (settled by Kaihanga, 2026-12-15): it's rebuilt as this module, so no player data needs migrating and
no switch is added. The contributor should hear this before the work starts, be offered the module, and keep credit for what
moves over.

## 6. Failure and abuse

| Case | Behaviour |
|---|---|
| Disconnecting to dodge a Hardcore death | The character stays in the world for the normal logout time; a death there counts |
| A server crash around a death | Only a recorded fall counts; a GM can restore a run |
| Passing wealth to a Hardcore character | Trade, mail and market are limited. Guild bank and account-bound items need the same rule: stage 1 lists every path |
| Crafting gear on another character | `crafted_by` is the character, not the account |
| Wearing allowed gear, then adding runes | `may_install_rune` refuses |
| Trading kills in War Mode | One paid kill per victim per hour, none for low-level victims |
| A member logs out or enters an instance before accepting a summon | Refused, with no cooldown spent |
| Two members summon at once | One open request per member; the second caller is told to wait |
| Summoning past a level or quest gate | `may_enter` refuses |
| Spamming summons | A per-character limit on the command |
| A reward mail fails | The reward stays pending and is retried at the next login |
| A forbidden item is already worn after a rule change | It stays until removed, then can't be worn again |

## 7. Tests

* **Rules:** a table per ruleset of award, level and expected result, including every boundary (creature at +2 and +3, level 47 and
  48, quality 2 and 3) and every combination in 1.2.
* **Core hooks:** each check refuses and explains, each call site is unchanged with no module, and a crashing check lets the
  action through.
* **Crafter field:** survives mail, guild bank and auction house.
* **Rewards:** the same level-up delivered twice pays once.
* **Wire tests on vm1:** join, gain XP, be refused an item, die in Hardcore, resurrect as a normal character with everything kept; two clients for trade
  refusal and for Together Forever's distance.
* **Summon:** every refusal, for caller and member; the cooldown spent once for five arrivals and not at all for none; two clients on
  vm1 for the real move. `may_enter` and real entry must agree on a table of places.
* **Data checks:** every listed creature, item and title exists; the beast lists leave no level gap.
* **Only a person with the client can check:** War Mode targeting, how refusals look, the message when a Hardcore run ends,
  whether the 169 swords look like katanas, and whether a summoned
  player arrives cleanly.

## 8. Build order

| Stage | What | Needs |
|---|---|---|
| 0 (#2309) | Checks, the wider `xp_award`, `player_death`, `rest_accrual`, `mail_reward`, `character_deleted` | #2252 |
| 1 (#2310) | The module, with Hardcore, Slow & Steady, Exhaustion, Vagrant, Lunatic | Stage 0 |
| 2 (#2311) | Trial of Heroism, Boaring Adventure, Way of the Samurai, with their data lists | Stage 1 |
| 3 (#2312) | `crafted_by`, then Traveling Craftsman | Stage 1 |
| 4 (#2313) | Together Forever: fellowships, shared XP, then the summon and its core calls (3.6) | Stage 1 |
| 5 (#2314) | War Mode, if its client test passed (run right after 1.2.4) | Stage 1; #1974 |

Stages 2 to 5 don't depend on each other. `crafted_by` is worth adding early, even alone: items crafted before it exists can
never count.

## 9. Decisions, all settled by Kaihanga (2026-12-15)

1. **After a Hardcore death.** *Settled:* the character plays on as a normal one. No player investment is invalidated.
2. **Leaving a ruleset early.** *Settled:* allowed and final, for every ruleset. Hardcore has a 10-minute delay.
3. **Quest XP in Trial of Heroism.** *Settled:* quests pay. Kills made for a quest pay only if the creature is 3+ levels above.
4. **Boaring Adventure's beasts.** *Settled:* a wider list per faction, shown as "boar-adjacent wildlife".
5. **Public pages.** *Settled:* only players who say yes, asked as they join.
6. **War Mode.** *Settled:* a client test right after 1.2.4 ships, with a throwaway build on the test server. War Mode goes ahead only
   if it passes.
7. **#894.** *Settled:* rebuilt as this module.

Smaller design choices made while writing, open to change: fellowships are same-faction only; the summon doesn't work into or out of
instances; a member offline for 14 days can be removed; fellowship members may group across Hardcore's limits.

## 10. Not checked

* Nothing here was run, and no client behaviour was tested.
* Whether the named gear, katanas, mounts and pets can be obtained on our server today.
* Whether a level 1 character can leave the tutorial.
* Whether quests award the eight proposed titles.
* Whether creature levels in our placement data match the live world. Creatures with a range wider than 8 levels were left out
  of the beast counts.
* Every path by which an item can become worn, or wealth can reach a Hardcore character.
* Whether the client has a window that could ask a player to accept a summon, and whether an existing item could be the ring.
* How a summon behaves for a mounted player: core gives them the full loading screen.
