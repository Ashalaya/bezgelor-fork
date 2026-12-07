# Discord tester sync

`discord_testers.py` makes the holders of one Discord role testers on the PTR, and takes it away again when they
lose the role. It is an operator script, not part of the server: it reads the Discord member list over the REST API
and changes role assignments on the production instance with `bezgelor-release --instance production eval`.
Python 3 standard library only.

The same bot also runs `discord_status_bot.py`, which answers `/status` and `/players` in the server: see
"Status bot". Each script works without the other.

```
python3 discord_testers.py                    # dry run (the default): what it would grant and revoke
python3 discord_testers.py --apply            # make the changes
python3 discord_testers.py --verbose          # also list the Discord ids of role holders with no linked account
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
2. **Invite it with no permissions.** OAuth2, URL Generator: scope `bot` only, no bot permissions (permissions
   integer 0). Open the URL and add it to the Bezgelor server. It only needs to be a member to read the member list;
   the sync never posts and never uses the gateway (only the status bot does, see "Status bot").
3. **Get the ids.** Discord, User Settings, Advanced, turn on Developer Mode. Right click the server icon, Copy
   Server ID (`DISCORD_GUILD_ID`). Server Settings, Roles, right click the role whose members get PTR
   access (on the Bezgelor server that is **Contributor**), Copy Role ID (`DISCORD_TESTER_ROLE_ID`).
4. **Get the token.** Bot, Reset Token, copy it once. Do not paste it anywhere but the env file.

## Token and ids on the server

```
install -d -m 700 ~/.config/bezgelor
install -m 600 discord-testers.env.example ~/.config/bezgelor/discord-testers.env
$EDITOR ~/.config/bezgelor/discord-testers.env     # token, guild id, role id, PTR realm id, owner account id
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

## Status bot (/status, /players and /records)

`discord_status_bot.py` lets the owner and the members holding the **Contributor** role in the Bezgelor Discord ask
the bot three things (`/records` has its own section below). It is the same bot (same application, same token) as the scripts above, and an operator script,
not a server feature. Standard library only.

```
/status    Bezgelor: online (ok)            /players    Bezgelor: 12 players online
           Build: 1a2b3c4d5e                            PTR: 3 players online
           Uptime: 2 d 3 h 7 min
           Listeners: auth up, realm up, world up
           PTR: online (ok)
```

When the health API does not answer, the reply is "the server is not answering": that is the status. The PTR lines
appear only when `BEZGELOR_PTR_HEALTH_URL` is set.

```
python3 discord_status_bot.py --check       # print the answers (and /records when configured); no Discord
python3 discord_status_bot.py --register    # create /status, /players and /records in the guild
python3 discord_status_bot.py               # run (the systemd service does this)
```

### Where the answers come from

The server's health API on the same machine, `GET http://127.0.0.1:4002/health` (`BEZGELOR_HEALTH_URL`; loopback
only, never opened to the internet): `status` (ok, degraded or down), `build`, `uptime_seconds`, the auth, realm and
world listeners (up, down or disabled) and `zones.players`, the players in the world's zones. The website's header
counts sessions instead, so the two can differ briefly. Each instance's report is kept
for 10 seconds, so a burst of commands reads the API once. Nothing else in the report is used: the reply is built
from fixed words, the whitelisted status words, a build id of letters and digits, and numbers. No name, account,
position, alert text or error text can reach a reply (a test plants them in the report and in the command), and
mentions are disabled on every reply. The player count is already public on the website.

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

* Anything but the three slash commands of this application: buttons, menus, autocomplete, modals, context menus and
  unknown names are ignored, and there is no command that changes anything.
* Any other Discord server, and direct messages (no reply at all).
* Members who are not allowed (above).
* More than 3 attempts per user per minute (`RATE_PER_USER`; a `/records` counts as 2) or 30 in all
  (`RATE_GLOBAL`), denied ones included: the user gets a short "too many requests" note that only they see.
* The token is read from the env file (mode 600, or refused), never printed or logged; the log has connection
  events and, every hour, counts (answered, denied, limited, ignored, errors), never names or command text, and user
  ids only for denied attempts with `--verbose`.

### The owner's steps

1. **Nothing to change on the bot.** It needs no intent and no permission.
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
   exactly these three (the list is replaced as a whole); run it again only when they change. If it answers 403, open the bot's invite URL again with
   the scopes `bot` and `applications.commands` and permissions 0 (that adds no permission).
5. **Show them to Contributors.** The commands start hidden from everyone but administrators. In Discord: Server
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

A public reply comparing the last complete UTC day with the day before (DoD) and with the same weekday a week
earlier (WoW), each line with the best day since that count began (🏆), then all-time totals. Counts and dates
only, never a name or an id. Days are **UTC** days (the login streak counts UTC days too). It looks like this
(production, 6 December, shortened):

```
📊 Bezgelor records (UTC days)
👥 Today so far: 20 players at the peak · yesterday 46 · same day last week 33
🏆 All-time peak: 46 on Sun 6 Dec

📅 Sun 6 Dec vs the day before (DoD) and vs Sun 29 Nov (WoW)
🔑 Logins: 763 · DoD 🔼 +32% · WoW 🔼 ×64 · 🏆 new best
🗑️ Deleted characters: 64 · DoD 🔽 −6% · WoW no data yet · 🏆 best 70 (Fri 4 Dec)
...
📚 All time (since each count began)
📜 Quests completed (all time): 37,728
🔥 Longest login streak running: 8 days
🎉 Quests completed passed 30,000!
```

🔼 🔽 ➖ are up, down and the same; "×64" is a rise of ten times or more; "no data yet" means that day is before the
count began (a day after it with no rows counts as 0). 🎉 appears when an all-time total passed a round number (a
multiple of its largest power of ten) yesterday or today.

**Where the numbers come from.** The production event store, read by two constant queries (`RECENT_SQL` and
`HISTORY_SQL` in the script; nothing from Discord reaches them, and a test checks they are sent byte for byte):

| Line | Source |
|---|---|
| Peak players | `event_rollups` `world.online` / `global` / `players`: the day's highest per-minute maximum |
| Logins | `game_events` `session.login` (a password login at the auth server; not `session.connected`) |
| New, deleted characters | `character.created`, `character.deleted` (they match `characters.inserted_at` and `deleted_at`) |
| Quests, creatures, deaths, level-ups | `quest.completed`; `combat.kill` (one row per creature killed by players); `combat.death` (any killer); `character.level_up` (one row per level) |
| Credits created, spent | `currency.changed` in credits (character currency 1: `subject_id` 1, or `data.currency_type` 1 on quest and reward rows), positive and negative amounts, without transfers between players (`mail`, `mail_send`, `trade`, `cod`) |
| Player mails | `mail.sent` with `kind` player (system mails left out) |
| Public event finishes | `public_event.finished`: one per player finishing an event (the store has no run id, so runs are not counted) |
| Login streak | `account_daily_logins.streak_days` of accounts that logged in today or yesterday: the longest streak still running (the longest ever is not stored) |

The recent query (the last 9 UTC days) runs at most once a minute and reads only the recent partitions; the history
query (every complete day: best days, totals, when each count began) at most every 10 minutes or when the UTC day
changes. On production on 6 December: 0.28 s and 0.08 s for the recent pair, 0.31 s and 0.24 s for the history
pair, 0.2 ms for the streak. The history query reads every day, so it grows with the store; it is cached and has a
10 s statement timeout. A failure is never cached.

**Fail safe.** The reply is always deferred ("thinking...") and then edited. When `psql` is missing, the database
does not answer, a query fails or times out, or a row is not a count, the reply is "Bezgelor records are
unavailable right now." The log gives the reason in a word; psql's own error text (which can name the host) is never
logged.

**How it reads the database: `psql` as a SELECT-only role.** The script stays standard library only, so it runs the
`psql` client (`BEZGELOR_RECORDS_PSQL`, default `psql` on the PATH) with the connection in its environment
(`PGHOST`, `PGUSER`, ...), never on its command line, and with `default_transaction_read_only=on` and a statement
timeout in `PGOPTIONS` and again at the top of each script. Those are belt and braces: the role's grants are what
make it read-only. `BEZGELOR_RECORDS_DATABASE_URL` in the env file is the connection:

* **Recommended: the local socket with peer authentication**, no password anywhere:
  `postgresql://bezgelor_records@/bezgelor_production?host=/run/postgresql`. Postgres maps the service's Unix user
  `bezgelor-discord` to the role (below).
* Or TCP with a password: `postgresql://bezgelor_records:PASSWORD@127.0.0.1:5432/bezgelor_production`. The password
  then sits in the env file (mode 600, read through `LoadCredential=`).

Unset, `/records` answers "unavailable" and the other two commands work as before.

**Operator steps (production changes: not done, they need the owner's approval).** As the postgres superuser on the
production server (`sudo -u postgres psql -d bezgelor_production`):

```sql
CREATE ROLE bezgelor_records LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS
  CONNECTION LIMIT 2;
ALTER ROLE bezgelor_records SET default_transaction_read_only = on;
ALTER ROLE bezgelor_records SET statement_timeout = '10s';
GRANT CONNECT ON DATABASE bezgelor_production TO bezgelor_records;
GRANT USAGE ON SCHEMA public TO bezgelor_records;
GRANT SELECT (occurred_at, type, character_id, subject_type, subject_id, amount, data) ON game_events
  TO bezgelor_records;
GRANT SELECT (minute, type, scope, field, max) ON event_rollups TO bezgelor_records;
GRANT SELECT (streak_days, last_login_on) ON account_daily_logins TO bezgelor_records;
```

The grants cover only the columns the queries read, on the partitioned parents (a query through the parent needs no
grant on the partitions). `characters` is not read (the event store has the same numbers), so it gets no grant, and
`game_events.ip`, `ip_hash`, `account_id` and `conn_id` stay unreadable. `data` is needed for the credits and mail
filters; it also holds the character name on `character.created` and `character.deleted` rows, which the queries
never select. For peer authentication add these lines, then `SELECT pg_reload_conf();`:

```
# pg_ident.conf
bezgelor_records   bezgelor-discord   bezgelor_records
# pg_hba.conf, above the general "local all all" line
local   bezgelor_production   bezgelor_records   peer map=bezgelor_records
```

Then put the URL in `/etc/bezgelor/discord-status-bot.env`, restart the service and check: `--check` prints the
`/records` reply, and `sudo -u bezgelor-discord psql -X "dbname=bezgelor_production user=bezgelor_records
host=/run/postgresql" -c 'SELECT count(*) FROM characters'` must answer "permission denied". Then run `--register`
once more (step 4) and allow Contributor on `/records` in Integrations (step 5).
