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

## Status bot (/status, /player-count and /player-details)

`discord_status_bot.py` lets the owner and the members holding the **Contributor** role in the Bezgelor Discord ask
the bot three things. It is the same bot (same application, same token) as the scripts above, and an operator script,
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
python3 discord_status_bot.py --check       # print both answers from the health API; does not touch Discord
python3 discord_status_bot.py --register    # once: create /status, /player-count and /player-details in the guild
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

`/player-details` adds the names of the characters in the world, from `GET http://127.0.0.1:4002/api/v1/players/online`
on the same loopback API (kept 10 seconds too). Only each row's `character_name` is read, and only a name made of
letters with single spaces, hyphens or apostrophes between them is shown; the account id and anything else in a row
are dropped. Names are sorted and cut at about 1,500 characters per realm ("+N more"). The reply is public in the
channel, like the others, and answers only the members allowed below. If that endpoint does not answer, the count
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

* Anything but the two slash commands of this application: buttons, menus, autocomplete, modals, context menus and
  unknown names are ignored, and there is no command that changes anything.
* Any other Discord server, and direct messages (no reply at all).
* Members who are not allowed (above).
* More than 3 attempts per user per minute (`RATE_PER_USER`) or 30 in all (`RATE_GLOBAL`), denied ones included:
  the user gets a short "too many requests" note that only they see.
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
   exactly these two; run it again only when they change. If it answers 403, open the bot's invite URL again with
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
