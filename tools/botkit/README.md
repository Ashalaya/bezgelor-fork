# Bezgelor bot kit (Python)

A small Python library for writing bots that play on a Bezgelor server, and a sample bot that uses it.
It is the first piece of the kit for the coming bot league: the library does what a player's hands do
(log in, walk, target, attack, talk, loot, chat) and shows you what the game client would see. Deciding
what to do, where to go and how to level is up to you.

The bot speaks the **real WildStar client protocol**, the same messages in the same order as the game
client. It gets no shortcuts from the server and never reads the server's database, code or files.
What the client knows from its own data files (names, quest givers, factions) your bot learns from **your
own** WildStar client, the same way.

* Pure Python, 3.11 or newer, standard library only (no dependencies).
* `asyncio` based: one bot is one coroutine; run several in one program if you like.

## Install

From a checkout of the Bezgelor repository:

```bash
python3 -m pip install ./tools/botkit          # or: pip install -e ./tools/botkit while you hack on it
```

Or skip installing and run it from the folder: `cd tools/botkit && python3 -m bezgelor_botkit.sample --help`.

## What you need

1. **A server and an account.** On someone else's server, register on its website. On a server you run,
   make an account for your bot from the repository root:

   ```bash
   MIX_ENV=dev mix run --no-start tools/botkit/scripts/create_test_account.exs bot@example.com 'a-password'
   ```

   (This is how the server's end-to-end tests make their accounts. It only opens the database, so it can run
   next to a running server.)

2. **The server's address.** The login server listens on port 6600 and the auth server on 23115; the auth
   server then tells the bot where the world server is (port 24000 by default). If the address it hands out
   can't be reached from your machine, pass `--world-host` (or `Bot(world_host=...)`).

3. **A knowledge file from your client** (optional, but the sample uses it to find creatures and quest
   givers by itself). It is made by the repository's offline extractors from your own client's tables:

   ```bash
   python3 -I tools/botkit/scripts/extract_gamedata.py \
       --client-db ~/.local/share/bezgelor/client-data/DB \
       --lang ~/.local/share/bezgelor/client-data/lang/en-US.bin \
       --out botkit-data.json
   ```

   `--client-db` is the folder of `.tbl` files unpacked from `ClientData.archive`, `--lang` the `en-US.bin`
   from `ClientDataEN.archive` ([tools/tbl_extractor/README.md](../tbl_extractor/README.md) explains how to
   get them). The file (about 3.5 MB) holds creature names, factions and quest givers, quest titles and
   prerequisites, the faction tree, the character creation options and ability names. It is made from your
   client: keep it to yourself.

## Run the sample

```bash
export BOTKIT_PASSWORD='a-password'
python3 -m bezgelor_botkit.sample --host 127.0.0.1 --email bot@example.com --data botkit-data.json
```

It logs in, lists the realms and characters, creates a character (a Veteran-start Exile human warrior
unless you say otherwise) or plays the one you name with `--name`, enters the world, walks a few metres,
fights the nearest creature it may fight, loots it, talks to the nearest quest giver and accepts a quest,
says "Botkit sample: done." in chat and logs out. It prints every event as it goes, then a summary:

```text
[   0.25] == in the world as Botkitmqwzj [536870926] PLAYER lvl 3 hp 1200/1200 at (4122.3, -687.0, -5246.5)
[   2.25] == walking 8 m from (4122.3, -687.0, -5246.5) to (4130.3, -687.0, -5246.5)
[   3.38] == fighting Yeti Snowstalker (creature 51126 [1073744357] NON_PLAYER lvl 3 hp 442/442 at ...)
[  16.57] combat: damage 20 536870926 -> 1073744357 spell 70033
[  30.55] combat: damage 30 536870926 -> 1073744357 spell 70033 (killed)
[  30.55] loot from unit 1073744357: 10 copper, 7299x1
[  32.55] looted 10 copper (by 536870926)
[  45.92] dialog with unit 1073744703
[  45.93] quest 10067 accepted 'The Pioneering League'
```

Without a knowledge file, name what to fight and whom to talk to by their Creature2 ids:
`--creature 51126 --quest-giver 71085 --quest 10067`. `--help` lists every option.

## The API

```python
import asyncio
from bezgelor_botkit import Bot, BotError
from bezgelor_botkit import events as ev

async def main():
    async with Bot("127.0.0.1") as bot:
        await bot.login("bot@example.com", "a-password")
        listed = await bot.characters()
        me = await bot.enter_world(listed.characters[0])

        async def watch():
            async for event in bot.events():
                print(event)
        asyncio.create_task(watch())

        # The nearest living creature, then fight it with the default attack and slot 0.
        yeti = bot.world.nearest(lambda u: u.is_creature and u.alive)
        await bot.move_near(yeti, 2.5)
        await bot.target(yeti)
        bot.start_auto_attack()
        while yeti.alive and yeti.guid in bot.world.units:
            try:
                print(await bot.cast(0))       # CastConfirmed or CastRefused
            except BotError as error:          # no answer (the press was ignored)
                print(error)
            await asyncio.sleep(1.0)
        await bot.stop_auto_attack()
        await bot.vacuum()
        await bot.say("Got it.")

asyncio.run(main())
```

### Logging in and characters

| Call | What it does |
|---|---|
| `Bot(host, sts_port=6600, auth_port=23115, world_host=None)` | One player's client. Use it with `async with`, or call `close()`. |
| `await bot.login(email, password, two_step_code=None)` | The login server (SRP6 password proof, RC4), the auth server, then the world server it hands out. Returns the realm (`ServerRealmInfo`). `two_step_code` is a function returning the 6-digit code for accounts with 2-Step Verification. |
| `await bot.realms()` | The realm list (`RealmEntry`: id, name, status, your character count). |
| `await bot.select_realm(realm_id)` | Move to another realm (the bot reconnects to its world server). |
| `await bot.characters()` | Your characters and the creation options the server allows (`ServerCharacterList`). |
| `await bot.create_character(name, creation_id, path=0)` | Make a character. `creation_id` is a row of the client's CharacterCreation table (race, class, sex, faction, start): `GameData.creation_id(class, race, faction)` finds it. Paths: 0 Soldier, 1 Settler, 2 Scientist, 3 Explorer. |
| `await bot.enter_world(character)` | Select a character and wait until the loading screen would be gone. Returns your unit. |

### Acting

| Call | What it does |
|---|---|
| `await bot.move_to((x, y, z), speed=7.0, within=0.5)` | Walk in a straight line, sending the position at the rate the server asks for (`ServerInstanceSettings`, 125 ms). No terrain, no paths: the height is interpolated. `await bot.stop()` ends a walk. |
| `await bot.move_near(unit, 3.0)` | Walk to within that many metres of a unit and face it. |
| `await bot.face(unit_or_point)` | Turn on the spot. |
| `await bot.target(unit)` | Select a target (`None` clears it). |
| `await bot.attack()` / `bot.start_auto_attack()` / `await bot.stop_auto_attack()` | The default attack (left click): one press, or pressed every 0.5 s until the target dies. |
| `await bot.cast(slot, target=None)` | Press the ability in action set slot `slot` (0 is the first). Returns `CastConfirmed` or `CastRefused` (with the server's CastResult). |
| `await bot.talk_to(unit)` | Talk to an NPC; returns when its dialog opens. |
| `await bot.accept_quest(quest_id)` | Accept a quest from the NPC you are talking to. |
| `await bot.complete_quest(quest_id, reward=0, communicator=False)` | Hand a quest in to its receiver (or by communicator). |
| `bot.can_vacuum()` / `await bot.vacuum()` | The Vacuum key (V): only pressed when the client would allow it (a lootable pinata in reach, cash at any distance). Returns what was taken. |
| `await bot.loot(pinata)` | Take one pinata, as clicking it does. |
| `await bot.say(text)` | Say something in chat. |
| `await bot.resurrect()` | Accept the resurrection offered after a death. |
| `await bot.send(message)` | Any client message from `bezgelor_botkit.client_messages`, for what the actions don't cover. |

Every action that waits raises `BotError` when the server refuses or doesn't answer in time.

### Watching

* `async for event in bot.events():` yields every event from then on (`events(messages=True)` adds every
  raw message). `await bot.wait_for(ev.UnitDied, lambda e: e.guid == target.guid, timeout=30)` waits for one.
* `bot.world` is what the client knows right now, already updated when an event arrives:
  * `world.me` (your unit), `world.units` (by unit id), `world.find(pred)` and `world.nearest(pred)`;
  * `Unit`: `guid`, `entity_type`, `creature_id` (Creature2 id), `name` (players), `position`, `rotation`,
    `health`, `max_health`, `level`, `faction`, `dead`, `in_combat`, `target_id`, `alive`, `is_creature`,
    `is_player`, `is_loot`;
  * `world.quests` (quest id to `QuestProgress`: state and objective progress), `world.completed_quests`;
  * `world.action_set` (slot to ability), `world.abilities` (your Ability inventory), `world.loot`
    (pinatas you may take).

| Event | When |
|---|---|
| `EnteredWorld`, `WorldChanged` | In the world; a map is loading (character select or a teleport). |
| `UnitAppeared`, `UnitDisappeared`, `UnitMoved` | A unit comes into view, leaves it, moves. |
| `VitalsChanged` | Health, maximum health or another stat of a unit changed. |
| `UnitDied`, `UnitRevived`, `CombatStateChanged`, `TargetChanged` | Deaths, combat state, a creature picking its target. |
| `CombatLogged` | A combat log line: damage, heals, deflects, ... (`entry.kind`, `amount`, `caster_id`, `target_id`, `spell4_id`, `killed`). |
| `QuestChanged` | A quest's state (accepted, achieved, completed, ...) or an objective's progress. |
| `ChatReceived`, `DialogOpened` | Chat lines; an NPC's dialog opening. |
| `LootDropped`, `LootTaken`, `ExperienceGained` | Loot on the ground, loot taken, experience. |
| `CastConfirmed`, `CastRefused`, `SpellStarted`, `SpellFinished` | Replies to your presses; spells cast around you. |
| `ActionSetChanged`, `ResurrectionOffered`, `ErrorReceived`, `Disconnected` | The ability bar, a death, a generic error, the end of the session. |
| `MessageReceived` | Every message from the server (with `events(messages=True)`), decoded or not. |

### Game knowledge (`GameData`)

```python
from bezgelor_botkit import GameData
from bezgelor_botkit.gamedata import Class, Faction, Race
data = GameData.load("botkit-data.json")
data.creature_name(51126)                 # 'Yeti Snowstalker'
data.disposition(me.faction, unit.faction)   # 'hostile', 'neutral' or 'friendly', as the client works it out
data.offers(creature_id, level, bot.world.completed_quests)   # quests it gives that look open to you
data.creation_id(Class.WARRIOR, Race.HUMAN, Faction.EXILE)    # a CharacterCreation row
```

## What the bot sends, and in what order

1. **Login server (STS, port 6600):** `/Sts/Connect`, `/Auth/LoginStart`, `/Auth/KeyData` (SRP6), then RC4,
   `/Auth/LoginFinish` (and the 2-Step code when asked), `/GameAccount/ListMyAccounts`, `/Auth/RequestGameToken`.
2. **Auth server (port 23115):** `ServerHello` in, `ClientHelloAuth` out (the game token); `ServerAuthAccepted`,
   `ServerRealmMessages` and `ServerRealmInfo` (world server address and session key) in, inside `ServerAuthEncrypted`.
3. **World server (port 24000):** everything inside `ClientEncrypted` / `ServerRealmEncrypted`, first with the
   key made from the client build, after `ClientHelloRealm` with the session key. Then `ClientCharacterList`,
   `ClientRealmList`, `ClientCharacterCreate`, `ClientCharacterSelect`; `ServerChangeWorld` and the world
   burst; `ClientEnteredWorld`; `ServerPlayerEnteredWorld`. In the world: `ClientEntityCommand` (movement),
   `ClientEntitySelect`, `ClientCastDefaultAttack`, `ClientCastSpell` (press and release),
   `ClientEntityInteract`, `ClientQuestAccept`, `ClientQuestComplete`, `ClientLootVacuum`, `ClientLootItem`,
   `ClientChat`, `ClientResurrectAccept`; `Server0635` answers every `ServerMovementControl`;
   `ClientPregameKeepAlive` every minute at character select.

The layouts follow the server's packet modules (`apps/bezgelor_protocol/lib/bezgelor_protocol/packets/`) and
the protocol reference in [docs/community/protocol](../../docs/community/protocol/README.md).

## What it doesn't do (yet)

* **Terrain and path finding.** `Bot` interpolates height along a straight line and can walk through
  hills and over gaps. In the source checkout, [CheckedBot](../traversal/README.md#check-a-walk-before-sending-it)
  can check that line against the current world's terrain, structures and props before sending it.
* **No zone changes on foot:** the client sends `ClientZoneChange` when it walks into another map zone, which
  needs map data the kit doesn't read. Teleports by the server work (the bot reloads and re-enters).
* **Quest eligibility is a hint:** `GameData.offers` checks level and the quests a quest needs, not the
  client's Prerequisite table; the sample simply tries and moves on when the server says no.
* Not decoded yet: inventory beyond the Ability items, vendors, groups, mail, path missions, mounts,
  client-side interaction windows (quest abilities), and most messages outside the basics. They all still
  arrive as `MessageReceived` with their name and bytes.
* No character deletion in the API (each sample run without `--name` creates a character; an account holds 12).

## Tests

```bash
cd tools/botkit
python3 -m unittest discover -s tests -t . -v
```

* `test_messages.py`: every message the kit packs or reads, against bytes made by the **server's own code**
  (`tests/golden/vectors.json`): server messages written by the server's encoders and decoded back to the same
  values (and read to the last bit); client messages compared byte for byte with what the server's test clients
  send, and read back by the server's readers. Also: every message id the kit uses equals the server's.
* `test_crypto.py`: the packet cipher, RC4 and an SRP6 exchange the server's SRP6 code accepted.
* `test_state.py`, `test_connection.py`: the world model, and the world connection against a stand-in server.
* `test_live_server.py`: the sample against a real server, start to finish (skipped unless `BOTKIT_E2E_EMAIL`
  is set; see the file).

The golden vectors are regenerated from the repository root with
`MIX_ENV=test mix run --no-start tools/botkit/golden/generate.exs` (it uses the server's test-support packers,
hence the test environment). `python3 -I tools/botkit/scripts/gen_opcodes.py --check` checks the message id table
against the protocol reference.

## License

The bot kit is under the [MIT License](LICENSE), so you can build on it, share your bot or keep it to
yourself as you like. The rest of Bezgelor, the server included, stays under the
[GNU Affero General Public License v3.0](../../LICENSE).
