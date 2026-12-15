# Discord tester sync

`discord_testers.py` makes the holders of one Discord role testers on the PTR, and takes it away again when they
lose the role. It is an operator script, not part of the server: it reads the Discord member list over the REST API
and changes role assignments on the production instance with `bezgelor-release --instance production eval`.
Python 3 standard library only.

When `DISCORD_LINKED_ROLE_ID` is set it also keeps the **Linked** role on Discord: the members whose Discord account
is linked to a live Bezgelor account have it (see "Linked role").

The same bot also runs `discord_status_bot.py`, which answers `/status`, `/player-count` and `/player-details` in the server: see
"Status bot". Each script works without the other.

```
python3 discord_testers.py                    # dry run (the default): what it would grant and revoke
python3 discord_testers.py --apply            # make the changes
python3 discord_testers.py --verbose          # also list the Discord ids of role holders with no linked account
                                              # and of the members the Linked role changes for
python3 -m unittest discover -s tools/community/discord_testers -p 'test_*.py'   # the tests, from the repo root
```

## What it does

1. Reads every member of the guild (`GET /guilds/{id}/members`, 1000 a page, waiting out 429s) and keeps those
   holding `DISCORD_TESTER_ROLE_ID`.
2. Matches them to accounts by the Discord account linked on the portal (`accounts.discord_id`; deleted accounts
   are skipped). Role holders with no linked account are only counted; `--verbose` prints their Discord ids, never
   names or emails.
3. Gives each matched account the Bezgelor role `BEZGELOR_TESTER_ROLE` (default **PTR Tester**) **for the PTR realm
   only** (`account_roles.realm_id` = `BEZGELOR_PTR_REALM_ID`). The role holds one permission, `testing.enter`,
   and on production it does one thing: live's realm list shows the PTR to the holder and live admits them to it.
   It opens no command, no Field Kit tool and no admin page on live, even if it were assigned for every realm, and
   a tester gets no tester tools on the live server.
4. Removes the role from accounts it gave it to that no longer hold the Discord role, or are no longer linked.

The changes use the functions the portal's user page uses: `BezgelorDb.Authorization.assign_role/4`,
`remove_role/2` and `log_action/6`, in one transaction. Each change is an audit entry (`user.assign_role` or
`user.remove_role`, details `via: "discord_tester_sync"`) written under the owner's account
(`BEZGELOR_OWNER_ACCOUNT_ID`), because the audit page needs an account for every entry.

### What it treats as its own

An assignment of the tester role **with no assigner and the PTR realm** is the sync's. It never removes any other:
one given on the portal (which records the admin as assigner) or for every realm is left alone and reported as
"held by hand". It never touches any other role, never revokes from the owner's account or from any account with a
staff permission, and does not grant a second assignment to an account that already holds the role in any form.
Do not give the tester role by hand with no assigner for the PTR realm (`BezgelorDb.Release.grant_role/2` with a
realm), or the sync will treat it as its own.

### Safety limits

The run refuses (exit 1, nothing changed) when:

* more than `MAX_CHANGES` accounts (default 25, or `--max-changes N`) would change; `--force-large` allows it;
* Discord shows **no** member with the role while accounts hold the sync's assignment. An outage, a missing
  intent or a wrong role id looks like that; to really empty the role, remove the remaining ones on the portal;
* the tester role does not exist on the instance, or holds any staff permission;
* `BEZGELOR_PTR_REALM_ID` is the instance's own realm id (the role would then count on production);
* `BEZGELOR_OWNER_ACCOUNT_ID` is not an account there.

A Discord error (401, 403, rate limited past five retries) or an eval failure exits 2 with nothing changed. The token
is never printed; the env file must be mode 600.

## Linked role

Players link their Discord account on the website's account settings page (docs/design/discord-link.md). The
**Linked** role shows that on the Discord server; staff match a request on the numeric user id, not on the role.

1. Reads the accounts with `bezgelor-release --instance <instance> eval`, the same path as the tester sync. A
   member qualifies when their Discord id is linked (`accounts.discord_id`) to an account that is not closed, not
   permanently banned (a suspension with no end), and has the badge shown (`accounts.discord_badge_hidden` false:
   the player's "Show the Linked role" setting). The columns come with the portal's linking change; until it is
   deployed the eval fails and this job exits 2 with nothing changed.
2. Gives the role to every guild member who qualifies and does not have it
   (`PUT /guilds/{guild}/members/{user}/roles/{role}`), and takes it from every member who has it and does not
   qualify (`DELETE`, same path): unlinked, account closed or banned, badge hidden, or never linked. Linked accounts
   whose Discord user is not in the guild are left alone. Each change carries the audit log reason "Bezgelor linked
   account sync", so Discord's own audit log shows it.
3. Prints counts and, for each change, the Bezgelor account id; `--verbose` adds the Discord id. Never names or
   emails.

The role appears within one run of the timer (10 minutes) of a link, and goes within one run of an unlink, a ban,
a closed account or a hidden badge.

Safety limits for this job (exit 1, nothing changed on Discord):

* more than `MAX_CHANGES` changes (`--force-large` allows it);
* nobody on Discord holds the Linked role while more than one member would get it: a wrong
  `DISCORD_LINKED_ROLE_ID`, or the first run after creating the role. Read the dry run, then run once by hand
  with `--apply --force-large`;
* no account qualifies while members hold the role: likely a database read problem. To really empty the role,
  remove it on Discord.

A role change Discord refuses (403: no Manage Roles, or the bot's role below Linked) stops the job with exit 2 and
says how many changes were made. The two jobs are independent: a refusal or error in one does not stop the other,
and the exit code is the worse of the two.

### Setting it up (the owner does this)

1. **Create the role.** Server Settings, Roles, Create Role: **Linked**, with no permissions. Copy its id
   (`DISCORD_LINKED_ROLE_ID` in `discord-testers.env`). It must not be the tester role.
2. **Give the bot Manage Roles.** Adding and removing a member's role needs the Manage Roles permission. A new
   invite uses permissions `268435456` (Manage Roles) instead of 0. For the bot already in the server, turn on
   Manage Roles on the bot's own role in Server Settings, Roles.
3. **Order the roles.** Discord lets a bot grant only roles below its own highest role. In Server Settings, Roles,
   drag the bot's role **above Linked** and keep it **below every staff role**, so the bot can manage Linked and
   nothing above it.
4. **Dry run, then the first run.** `python3 discord_testers.py` and read the Linked role lines; then
   `python3 discord_testers.py --apply --force-large` once. The timer keeps it from then on.

## The PTR gate (what must exist first)

The script's whole interface to the PTR is **one named role on production, assigned for the PTR's realm id**. It
does not decide who may enter the PTR or what they may do there. Before `--apply` is useful:

1. The role exists on production holding **only `testing.enter`** ("Enter the test world"): the built-in role
   "PTR Tester", which the server seeds (or the name in `BEZGELOR_TESTER_ROLE`). `testing.enter` is not a staff
   key, so the script's staff check passes it; the script does not create the role.
2. The PTR's entry check admits an account that holds `testing.enter` for the PTR's realm on production (the
   realm row's `required_permission`, checked by live's realm list, realm select and handoff), and refuses one
   that does not. Until the row requires it, the assignments exist but grant nothing.
3. Tester commands on the PTR come from the PTR itself: `INSTANCE_NAME=testing` gives everyone there the Tester
   role (`tester.tools`), so whoever the gate admits has them, and losing the Discord role loses both. Off a test
   world the tester tools do not count, so none of this reaches the live server.

## Discord setup (the owner does this)

1. **Create the bot.** <https://discord.com/developers/applications>, New Application, then Bot. Turn off Public Bot.
   Under Privileged Gateway Intents turn on **Server Members Intent** (the member list needs it). Leave the others off.
2. **Invite it.** OAuth2, URL Generator: scope `bot` only. For the tester sync alone no bot permission is needed
   (permissions integer 0): it only reads the member list. To keep the Linked role, choose **Manage Roles**
   (permissions integer `268435456`); see "Linked role". Open the URL and add it to the Bezgelor server. The sync
   never posts and never uses the gateway (only the status bot does, see "Status bot").
3. **Get the ids.** Discord, User Settings, Advanced, turn on Developer Mode. Right click the server icon, Copy
   Server ID (`DISCORD_GUILD_ID`). Server Settings, Roles, right click the role whose members get PTR
   access (on the Bezgelor server that is **Contributor**), Copy Role ID (`DISCORD_TESTER_ROLE_ID`); and the
   Linked role, if it is kept (`DISCORD_LINKED_ROLE_ID`).
4. **Get the token.** Bot, Reset Token, copy it once. Do not paste it anywhere but the env file.

## Token and ids on the server

```
install -d -m 700 ~/.config/bezgelor
install -m 600 discord-testers.env.example ~/.config/bezgelor/discord-testers.env
$EDITOR ~/.config/bezgelor/discord-testers.env     # token, guild id, role ids, PTR realm id, owner account id
```

Run it as the user that runs `bezgelor-release` (root, as in docs/deploy/README.md), or set
`BEZGELOR_RELEASE_CMD="sudo -n bezgelor-release"`. A sudo rule for `bezgelor-release ... eval` is as strong as root:
it runs any code, so prefer running the sync as root over adding one.

## Every 10 minutes

`systemd/` has a user service and timer. Copy `discord_testers.py` to `~/bezgelor-tools/discord_testers/` (or change
the path in the service), copy both units to `~/.config/systemd/user/`, then:

```
systemctl --user daemon-reload
systemctl --user enable --now bezgelor-discord-testers.timer
loginctl enable-linger "$USER"        # keep the timer running with nobody logged in
journalctl --user -u bezgelor-discord-testers.service
```

Run a dry run by hand first and read it; the service applies.

## Status bot (/status, /player-count, /player-details, /records and /datacube)

`discord_status_bot.py` lets the owner and the members holding the **Contributor** role in the Bezgelor Discord ask
the bot four things (`/records` has its own section below), and lets **anyone** in the server look things up with
`/datacube` (next section). It is the same bot (same application, same token) as the scripts above, and an operator script,
not a server feature. Standard library only.

```
/status    Bezgelor: online (ok)            /player-count    Bezgelor: 12 players online
           Build: 1a2b3c4d5e                                 PTR: 3 players online
           Uptime: 2 d 3 h 7 min
           Listeners: auth up, realm up, world up
           Players: 12 players online
           PTR: online (ok), 3 players online

/player-details    Bezgelor: 12 players online
                   Aurin Name, Draken Name, ... (every character in the world, by name)
                   PTR: 3 players online
                   Another Name, ...
```

When the health API does not answer, the reply is "the server is not answering": that is the status. The PTR lines
appear only when `BEZGELOR_PTR_HEALTH_URL` is set.

```
python3 discord_status_bot.py --check       # print the answers (and /records when configured); no Discord
python3 discord_status_bot.py --register    # create /status, /player-count, /player-details and /records in the guild
python3 discord_status_bot.py               # run (the systemd service does this)
```

### Private by default, `public` to post

Every answer is **private**: only the member who asked sees it (Discord's "Only you can see this"), so asking
never fills the channel. Each command has an optional `public` option; `public:True` posts the answer in the channel
for everyone instead. A private answer carries a **Post in channel** button (in the card's language for
`/datacube`): pressing it posts the same answer publicly, read fresh, with no button. The button's id names only the
command, or for `/datacube` the entry's type, id and language, never anything typed, and the press goes through the
same checks as the command: the role check for the restricted commands (a button passed on cannot reach someone
without the role), the per-member rate limits, and for `/datacube` the checked type and id. Errors, refusals and
"too many requests" stay private and have no button. `/rescue` and `/restore` are always private.

### /datacube (open to everyone)

```
/datacube query:<what to look up>  [type:<items, quests, creatures, spells, ...>]  [language:<English, Deutsch, Français>]  [public:True]
```

Looks the words up in [Datacube](https://datacube.nexus), the public WildStar database, and answers with one embed
(private unless `public:True`, see above): the entry's name linked to its Datacube page, its description, every fact Datacube's own page shows for
that kind of entry, and its related entries. Items: quality (also the colour), family, category, type, slot,
required and item level, power, armor, weapon damage, assault power, binding (bind on pickup or equip), stack,
durability, sell price (platinum, gold, silver, copper), unique, classes, game ID, stats. Creatures: zone, level,
rank, group size, health, shield, interrupt armor, assault and support power, vendor, rare. Quests: level, minimum
level, category, episode, faction, XP, money reward, game ID. Spells: class, tier, cast, range, cooldown, cost,
target, mobility, school, game ID. Schematics, decor, skies and the rest have theirs (tradeskill, price, path, goals,
points, ...). Then the lists, up to six names each with "+N more": dropped by, sold by, quest reward, salvages into,
objectives, rewards, quest givers, targets, zones, materials, and so on. Up to four other matches close the card:
for typed text the next search results, for a picked suggestion other entries with the same name. The card stops
adding fields before Discord's limits (25 fields, 6,000 characters).

* **Autocomplete:** while typing `query`, Discord lists up to 10 matching names (in the chosen language, narrowed by
  `type` when it is set). Picking one shows exactly that entry; submitting plain text shows the best match.
* **Language:** optional. Left out, the reply is in English. `Deutsch` and `Français` use Datacube's translated
  names and texts and the bot's translated labels; whatever Datacube has no translation for stays English.
* **Who:** every member of the configured guild, with no role check (the other commands stay restricted to Contributors).
  `--register` creates it without the hide-from-everyone default the others get.
* **What leaves the machine:** only the search words, sent to `https://api.datacube.nexus/v1` (no key; the API is
  free for non-commercial use and asks for a link back, which every embed carries). Never a user, channel, guild or
  token. The reply is built from fixed text and fields read from Datacube's answer: markup tags are removed, Discord
  formatting is escaped, text is cut to length, the page link is rebuilt from a checked type and id, and mentions are
  disabled. The footer says the data comes from datacube.nexus with no guarantee of accuracy; Datacube's data is the
  WildStar archive and can differ from what Bezgelor serves.
* **Politeness:** answers are kept for 10 minutes, at most 60 requests a minute go to Datacube, each waits at most
  2.5 seconds, and after any failure (down, 429, bad answer) Datacube is left alone for 30 seconds while replies say
  it is not answering. Per member: 3 lookups per minute (the same `RATE_PER_USER` as the other commands) and 30
  suggestion requests per 10 seconds. It runs on its own thread, so it never waits behind a health check.
* **Reply limits:** the answer appears a second or two later ("thinking..." first); a lookup that finds nothing says
  so without repeating what was typed.

### Where the answers come from

The server's health API on the same machine, `GET http://127.0.0.1:4002/health` (`BEZGELOR_HEALTH_URL`; loopback
only, never opened to the internet): `status` (ok, degraded or down), `build`, `uptime_seconds`, the auth, realm and
world listeners (up, down or disabled) and `zones.players`, the players in the world's zones. The website's header
counts sessions instead, so the two can differ briefly. Each instance's report is kept
for 10 seconds, so a burst of commands reads the API once. Nothing else in the report is used: the reply is built
from fixed words, the whitelisted status words, a build id of letters and digits, and numbers. No name, account,
position, alert text or error text can reach a reply (a test plants them in the report and in the command), and
mentions are disabled on every reply. The player count is already public on the website.

`/player-details` adds the names of the characters in the world, from `GET http://127.0.0.1:4002/api/v1/players/online`
on the same loopback API (kept 10 seconds too). Only each row's `character_name` is read, and only a name made of
letters with single spaces, hyphens or apostrophes between them is shown; the account id and anything else in a row
are dropped. Names are sorted and cut at about 1,500 characters per realm ("+N more"). The reply is private unless
`public:True` or the button posts it, like the others, and answers only the members allowed below. If that endpoint does not answer, the count
is shown with "(names unavailable)".

### How it connects (nothing listens)

Discord can deliver commands two ways: to a public HTTPS endpoint, or over the gateway. The bot uses the **gateway**:
one outbound websocket to Discord, kept open, so no port, URL or certificate is needed on our side. It identifies
with **intents 0**: slash commands arrive without any intent, so it needs no privileged intent and receives no
messages, members or presence. It answers each command over REST with the interaction callback, at once when the
report is cached, otherwise "thinking..." first and the answer within a second or two (Discord wants an answer
within 3 seconds). The websocket client is part of the script (TLS through Python's `ssl` with certificate and host
checks, RFC 6455 framing, masking, ping and pong, close, fragmented messages, no compression). It keeps the session
alive with heartbeats, resumes after a dropped connection, and reconnects with growing pauses (up to a minute). A
close that retrying cannot fix (a bad or reset token, code 4004) exits 2, and systemd does not restart it.

### Who is answered

The bot decides this itself, on every command, from what Discord sends with it: a member is answered when one of
their roles (`member.roles`) is in `DISCORD_ALLOWED_ROLE_IDS` (the Contributor role's id), when their user id is in
`DISCORD_ADMIN_USER_IDS`, or when they own the Discord server (the owner's id is read once with
`GET /guilds/{id}`; if that fails, only the two lists count, and it is tried again after 10 minutes). With both lists
empty nobody is answered, the owner included, and the log says so at start. Anyone else gets "You do not have access
to this command.", seen only by them, which says nothing about the server and repeats nothing they typed.

`--register` also sets the commands' default permissions so Discord shows them only to administrators until a role
is allowed (step 5 below). That only tidies the command list: the bot's own check is the one that counts, so a
mistake in Discord's settings cannot open the commands to everyone.

### What it refuses

* Anything but this application's slash commands (and `/datacube`'s autocomplete): buttons, menus, modals, context
  menus and unknown names are ignored. The only commands that change anything are `/rescue` and `/restore`, which
  exist only when the admin API is configured and answer only the users listed for them (see "/rescue and /restore").
* Any other Discord server, and direct messages (no reply at all).
* Members who are not allowed (above).
* More than 3 attempts per user per minute (`RATE_PER_USER`; a `/records` counts as 2) or 30 in all
  (`RATE_GLOBAL`), denied ones included: the user gets a short "too many requests" note that only they see.
* The token is read from the env file (mode 600, or refused), never printed or logged; the log has connection
  events and, every hour, counts (answered, denied, limited, ignored, errors), never names or command text, and user
  ids only for denied attempts with `--verbose`.

### The owner's steps

1. **Nothing to change on the bot.** The status bot needs no intent and no permission (the Linked role's Manage
   Roles is for the sync above).
2. **On the production server, as root**, a user for the bot, the script and the env file:

   ```
   useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin bezgelor-discord
   install -D -m 644 discord_status_bot.py /opt/bezgelor-tools/discord_status_bot.py
   install -m 600 discord-status-bot.env.example /etc/bezgelor/discord-status-bot.env
   $EDITOR /etc/bezgelor/discord-status-bot.env      # the bot token, the guild id, who is answered;
                                                     # the PTR's health URL if any
   ```

   Who is answered: `DISCORD_ALLOWED_ROLE_IDS=<the Contributor role's id>` (the same id as `DISCORD_TESTER_ROLE_ID`
   in `discord-testers.env`) and, optionally, `DISCORD_ADMIN_USER_IDS=<your Discord user id>`.

   It is a separate env file from the other two scripts (they run elsewhere, or as another user). After a token
   reset in the Developer Portal, put the new token in all three.
3. **Check the answers** without Discord:
   `python3 /opt/bezgelor-tools/discord_status_bot.py --check --env-file /etc/bezgelor/discord-status-bot.env`
4. **Register the commands once:**
   `python3 /opt/bezgelor-tools/discord_status_bot.py --register --env-file /etc/bezgelor/discord-status-bot.env`.
   They are guild commands, so they appear at once. It replaces this application's commands in that guild with
   exactly these (`/status`, `/player-count`, `/player-details`, `/records`, `/datacube`, and `/rescue` and `/restore` with the admin API; the
   list is replaced as a whole); run it again only when they change. If it answers 403, open the bot's invite URL again with
   the scopes `bot` and `applications.commands` and permissions 0 (that adds no permission).
5. **Show them to Contributors.** `/status`, `/player-count`, `/player-details` and `/records` start hidden from everyone but administrators (`/datacube`
   is visible to all). In Discord: Server
   Settings, Integrations, the bot, Manage; under Roles & Members add **Contributor** (for both commands, or for
   each). Skipping this only hides them; it never lets anyone else in.
6. **Start it:** copy `systemd/bezgelor-discord-status-bot.service` to `/etc/systemd/system/`, then
   `systemctl daemon-reload && systemctl enable --now bezgelor-discord-status-bot`. The unit runs as
   `bezgelor-discord`, reads the env file through `LoadCredential=` (the file stays root's), and is hardened
   (`NoNewPrivileges`, `ProtectSystem=strict`, no capabilities, nothing writable but a private `/tmp`).
7. **See it work:** `journalctl -u bezgelor-discord-status-bot -f` shows how many roles and admin users it answers
   (or a warning that it answers nobody) and `gateway ready`; type `/status` in Discord as a Contributor, and ask
   someone without the role to try: they should get "You do not have access to this command."
   To stop it answering: `systemctl disable --now bezgelor-discord-status-bot`.

### /records

A reply (private unless posted, as above) comparing the last complete UTC day with the day before (day-over-day, DoD) and with the same
weekday a week earlier (week-over-week, WoW), each line with the best day since that count began (🏆), then
all-time totals. Counts and dates
only, never a name or an id. Days are **UTC** days (the login streak counts UTC days too). It looks like this
(production, 6 December, shortened):

```
📊 Bezgelor records (UTC days)
👥 Today so far: 24 players at the peak · yesterday 46 · same day last week 33
🏆 All-time peak: 46 on Sun 6 Dec

📅 Sun 6 Dec vs the day before (day-over-day, DoD) and vs Sun 29 Nov (week-over-week, WoW)
🔑 Logins: 763 · DoD 🔼 +32% · WoW 🔼 ×64 · 🏆 new best
⚔️ Dungeon bosses defeated: 3 · DoD ➖ · WoW 🔼 from 0 · 🏆 equals the best
🏹 Expedition and adventure bosses defeated: 101 · DoD 🔼 +74% · WoW 🔼 from 0 · 🏆 new best
🐉 Raid bosses defeated: 0 · DoD ➖ · WoW ➖ · 🏆 none yet
💰 Gold earned: 1,290 gold · DoD 🔼 +41% · WoW 🔼 ×987 · 🏆 new best
💸 Gold spent: 276 gold · DoD 🔽 −32% · WoW 🔼 ×4,563 · 🏆 best 500 gold (Fri 4 Dec)
...

📚 All time (since each count began)
📜 Quests completed (all time): 38,201 · 🎉 passed 30,000 since yesterday
⚔️ Dungeon bosses defeated (all time): 10 · 🎉 passed 10 since yesterday
🏹 Expedition and adventure bosses defeated (all time): 178 · 🎉 passed 100 since yesterday
🔥 Longest login streak running: 8 days
```

🔼 🔽 ➖ are up, down and the same; "×64" is a rise of ten times or more; "no data yet" means that day is before the
count began (a day after it with no rows counts as 0; the boss counts began with the combat events, on 29 November,
so a day without a raid boss is 0). 🎉 appears when an all-time total passed a round number (a multiple of its
largest power of ten) yesterday or today. Money is shown as players see it: whole gold (10,000 copper) from 1 gold
up, silver below that; percentages are worked out on the exact amounts. The reply stays within Discord's 2,000
(counted in UTF-16 units, where an emoji is two): when the numbers grow past that, the repeated "(all time)" goes
first, and only then whole lines from the end, ending with "…".

**Where the numbers come from.** The production event store, read by two constant queries (`RECENT_SQL` and
`HISTORY_SQL` in the script; nothing from Discord reaches them, and a test checks they are sent byte for byte):

| Line | Source |
|---|---|
| Peak players | `event_rollups` `world.online` / `global` / `players`: the day's highest per-minute maximum |
| Logins | `game_events` `session.login` (a password login at the auth server; not `session.connected`) |
| New characters | `character.created` (it matches `characters.inserted_at`) |
| Quests, creatures, deaths, level-ups | `quest.completed`; `combat.kill` (one row per creature killed by players); `combat.death` (any killer); `character.level_up` (one row per level) |
| Dungeon, expedition and adventure, raid bosses defeated | `encounter.defeated` of a creature in the script's `BOSSES` table for that world, each (world, instance, creature) once a day, so a wipe and a re-kill in one run counts once (see "Bosses" below) |
| Gold earned, spent | `currency.changed` in the player's money (character currency 1: `subject_id` 1, or `data.currency_type` 1 on quest and reward rows; amounts in copper), positive and negative amounts, without transfers between players (`mail`, `mail_send`, `trade`, `cod`). Earned: loot, quest and reward money, vendor sales, salvage. Spent: vendor purchases and buybacks, repairs, taxis and transport, abilities, housing, costumes and dyes, market and postage fees |
| Player mails | `mail.sent` with `kind` player (system mails left out) |
| Public events finished (per player) | `public_event.finished`: one per player finishing an event (the store has no run id, so runs are not counted) |
| Login streak | `account_daily_logins.streak_days` of accounts that logged in today or yesterday: the longest streak still running (the longest ever is not stored) |

**Bosses.** `BOSSES` in the script is a constant derived from the instance data
(`apps/bezgelor_data/priv/data/instances/*.json`): every encounter with role `boss`, normal and veteran creature ids
and the units of multi-creature fights (Stormtalon's Lair has no roles: its three bosses count, its two "(optional,
random)" minibosses do not). Three groups, three lines: "dungeon", the classic five-player dungeons (Stormtalon's
Lair, Skullcano, Sanctuary of the Swordmaiden, Ruins of Kel Voreth, Protogames Academy, Ultimate Protogames: 6
worlds, 52 creature ids); "expedition", the expeditions and adventures (8 expeditions, Fragment Zero among them, and 6
adventures: 14 worlds, 100 ids); "raid" (Datascape, Genetic Archives, Redmoon Terror, Initialization Core Y-83: 4
worlds, 57 ids). Minibosses, ordinary enemies a script runs as encounters (Fragment Zero's waves, about 4,100 of its 4,300
`encounter.defeated` rows), the new player tutorial (world 3460), micro instances, PvP maps and open-world bosses
(world 51) are not counted. A test checks the table against the data both ways; regenerate it when the data changes.
On production up to 7 December: dungeons 10 (Protogames Academy, all its first boss), expeditions and adventures
178 (all Fragment Zero, in 53 runs), raids 0.

The recent query (the last 9 UTC days) runs at most once a minute and reads only the recent partitions; the history
query (every complete day: best days, totals, when each count began) at most every 10 minutes or when the UTC day
changes. On production on 7 December (04:30 UTC), run as the role: 0.46 s and 0.07 s for the recent pair, 0.40 s and
0.22 s for the history pair. The history query reads every day, so it grows with the store; it is cached and has an
8 s statement timeout. A failure is never cached.

**Fail safe.** The reply is always deferred ("thinking...") and then edited. When `psql` is missing, the database
does not answer, a query fails or times out (a missing grant included), or a row is not a count, the reply is
"Bezgelor records are unavailable right now." The log gives the reason in a word; psql's own error text is never
logged.

**How it reads the database: `psql` over the local socket, as itself.** The script stays standard library only, so
it runs the `psql` client as the bot's own OS user:

```
psql -h /var/run/postgresql -d bezgelor_production -U bezgelor-discord -X -q -A -t -F <tab> -v ON_ERROR_STOP=1 -f -
```

The role is named like the service's Unix user, `bezgelor-discord`, so Postgres's peer authentication on the local
socket lets it in with no password, no connection string and no `pg_ident.conf` mapping. `default_transaction_read_only=on`
and a statement timeout are also set in `PGOPTIONS` and at the top of each script; those are belt and braces, the role's
grants and settings are what make it read-only. The env file can change the socket directory, the database, the role
and the psql binary (`BEZGELOR_RECORDS_SOCKET_DIR`, `BEZGELOR_RECORDS_DATABASE`, `BEZGELOR_RECORDS_ROLE`,
`BEZGELOR_RECORDS_PSQL`); the defaults are production's. Each value is checked so psql cannot read it as an option.

**The role exists on production** (created by the operator with the owner's approval, 2026-12-06). For the record,
its definition as read back from `pg_roles` and the grants as `information_schema` lists them:

```sql
CREATE ROLE "bezgelor-discord" LOGIN NOSUPERUSER NOINHERIT NOBYPASSRLS CONNECTION LIMIT 3;
ALTER ROLE "bezgelor-discord" SET default_transaction_read_only = on;
ALTER ROLE "bezgelor-discord" SET statement_timeout = '8s';
ALTER ROLE "bezgelor-discord" SET idle_in_transaction_session_timeout = '10s';
GRANT SELECT ON game_events, event_rollups TO "bezgelor-discord";          -- the partitioned parents
GRANT SELECT (id, inserted_at, deleted_at) ON characters TO "bezgelor-discord";
GRANT SELECT (account_id, total_days, streak_days, last_login_on) ON account_daily_logins TO "bezgelor-discord";
```

The queries read `game_events`, `event_rollups` and `account_daily_logins(streak_days, last_login_on)`; without the
last two columns the history query is refused and every `/records` answers "unavailable". `characters` is not read
(the event store has the same numbers), so its grant could go. Run as the role, `SELECT name FROM characters` is
refused.

To switch it on: deploy the script, restart the service, check with `--check` (it prints the `/records` reply), run
`--register` once more (step 4) and allow Contributor on `/records` in Integrations (step 5).

### /rescue and /restore (game-master commands, owner only)

Two commands for the everyday asks of a stuck player and a lost item. They call the server's **admin API**
(`BezgelorApi.Admin.Router`, docs/deploy/README.md, "The admin API"), which listens on 127.0.0.1 only, does exactly
these four things and audits each one under the owner's account in the portal's audit log:

```
/rescue character:<name> [reason]                       to the bind point, else the faction capital, else the
                                                        starting place; online now, offline at the next login
/restore item character:<name> item_id:<id> [count] [reason]    mail the item from the Game Master
/restore mail character:<name>                          list the character's removed mail (log id, date, contents)
/restore mail character:<name> log_id:<id> [again] [reason]     send that mail's contents again (once, unless again)
```

**Who:** only the Discord user ids in `DISCORD_GM_USER_IDS`. Roles, `DISCORD_ADMIN_USER_IDS` and the guild owner do
not count for these two; with the list empty nobody is answered. Everyone else gets "You do not have access to this
command." and the admin API is not called.

**Answers** are ephemeral (only the caller sees them) and built from fixed words, numbers, and the character and item
names the admin API returns (shown only when they are plain text). The caller's text, the reason and mail subjects
are never repeated. Each costs 2 against the per-user rate limit; the admin API allows 30 requests a minute.

**Switching them on:**

1. On the server, a token: `openssl rand -hex 32`. Put it in the instance's env file as `ADMIN_API_TOKEN`, with
   `ADMIN_API_ACCOUNT_ID=<the owner's account id>`, and restart the instance (the admin API starts only with both).
2. In `/etc/bezgelor/discord-status-bot.env`: `BEZGELOR_ADMIN_API_TOKEN=<the same token>` and
   `DISCORD_GM_USER_IDS=<your Discord user id>` (`BEZGELOR_ADMIN_API_URL` defaults to `http://127.0.0.1:4004`; it
   must be http on a loopback address).
3. `--register` once more (the two commands are registered only when the token is set), restart the bot. Leave the
   two commands hidden in Integrations: the bot's own check is the one that counts.

Without the token the bot registers and answers neither command, exactly as before.
