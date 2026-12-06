# Discord tester sync

`discord_testers.py` makes the holders of one Discord role testers on the PTR, and takes it away again when they
lose the role. It is an operator script, not part of the server: it reads the Discord member list over the REST API
and changes role assignments on the production instance with `bezgelor-release --instance production eval`.
Python 3 standard library only.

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
   it never posts and never uses the gateway.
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
