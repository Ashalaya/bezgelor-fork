# Production go-live

This runbook takes a Bezgelor production server from nothing to a public game and website at bezgelor.com.
It is written for the operator who runs the server. The mechanics of the tools are in
[README.md](README.md); this page gives the order of the work, the values to set and the checks.

Read it in full before the go decision. Nothing in it creates, buys or changes anything until you run
a command that does.

The site is one Hetzner Cloud server running one Bezgelor instance named `production`. The server runs
the release (website, login server, realm server, world server and health API), Postgres 16 on the same
machine, Caddy for HTTPS, and a nightly database dump that is copied to an S3-compatible store.

## 1. What is bought, and what it costs

| Item | Choice | Monthly cost | Notes |
|---|---|---|---|
| Server | Hetzner Cloud **CPX32**: 4 vCPU (AMD, shared), 8 GB RAM, 160 GB NVMe, 20 TB traffic, in Falkenstein (fsn1), Nuremberg (nbg1) or Helsinki (hel1) | **EUR 35.99** excl. VAT | Price as listed on Hetzner's Regular Performance page on 2026-10-24. The listed price includes the primary IPv4 address; confirm this on the order screen. |
| Server, US alternative | **CPX31**: 4 vCPU, 8 GB, 160 GB NVMe, 3 TB traffic, in Ashburn (ash) or Hillsboro (hil) | EUR 62.99 excl. VAT | Choose it only if most players are in North America. The European plan is cheaper and matches the one used for this runbook. |
| Hetzner server backups (optional) | Hetzner's own backups of the whole server | Shown on the order screen; not checked for this runbook | Off-server database copies are set up by this runbook regardless. |
| Off-server backups | Your vaults3 bucket (S3 API), accessed with restic | **Ask:** no price for vaults3 is recorded in this repository | restic and its encryption are free. Size the bucket after the first dumps: with 7 daily and 4 weekly snapshots, the bucket holds at most 11 dumps before restic's deduplication. |
| Mail | Resend, the bezgelor.com domain | Check Resend's plan page before go day | No price is recorded in this repository. The release needs one API key with sending access. |
| Domain | bezgelor.com, already registered | No change | |

Expected total for the server and the mail plan you choose: **EUR 35.99 per month plus VAT**, before the
optional items. Prices are net amounts as listed by Hetzner on the date above. Confirm them on the order
screen. When this runbook was written, Hetzner's price page showed the order button of this type as unavailable.
Confirm on the order screen that the type can be ordered in the chosen location before go day. If it cannot, ask
before you pick another type: a smaller type is not suitable.

Why this size: the release uses about 1.8 GB of memory idle with the open-world zones running (measured by the
project on 2026-10-19). Players and dungeon instances add to it, and Postgres takes a share. The first build
compiles Erlang and Elixir on the server, which needs memory too; provisioning adds a 4 GB swap file for it. The
testing instance runs on a machine of the same class, 4 vCPU and 8 GB. The memory of this size is the smallest that
holds the release, Postgres and the build together, with the swap file for the build.

## 2. Ports and firewall

Players' clients reach these ports. Nothing else is open to the internet.

| Port | Protocol | Who uses it | Opened by |
|---|---|---|---|
| 22 | TCP | You, over SSH (rate-limited by ufw) | `provision.sh` |
| 80 | TCP | Let's Encrypt (the certificate check) and the redirect to HTTPS | `provision.sh` |
| 443 | TCP | The website (Caddy, then the portal) | `provision.sh` |
| 6600 | TCP | Game clients: the login server (STS) | `bezgelor-instance add --auth` |
| 23115 | TCP | Game clients: the realm server | `bezgelor-instance add --auth` |
| 24000 | TCP | Game clients: the world server | `bezgelor-instance add` |

These stay on the loopback address and are never opened: the portal (4000), the health API (4002), Postgres
(5432) and the Erlang distribution port used by `bezgelor-release remote` (epmd and the node listen on 127.0.0.1).

The game client also takes a `/patcher` address on its command line, set to the same host name. The
repository has no patch server; see section 11, open item 1, for what is and is not known about it.

An optional second firewall in front of the server is the Hetzner Cloud Firewall. Its rules would be the
table above, with port 22 limited to your own address. It does not replace the ufw rules.

## 3. DNS

Records are set at the registrar where bezgelor.com is registered. The server's address is known once the server
is created (step 4). The values in the table below are placeholders; the first two are the server's own
addresses.

| Name | Type | Value | Note |
|---|---|---|---|
| `bezgelor.com` | A | `SERVER_IPV4` | The server's public IPv4 address |
| `bezgelor.com` | AAAA | `SERVER_IPV6`, or no record | Must be the server's own IPv6 address, or be deleted |
| `www.bezgelor.com` | A | `SERVER_IPV4` | Or a CNAME to `bezgelor.com` |
| the DKIM name Resend shows (`<name>._domainkey.bezgelor.com`) | TXT | the value Resend shows | Copy both exactly as the Resend dashboard shows them |
| `send.bezgelor.com` (or the return-path name Resend shows) | MX | the value Resend shows | |
| `send.bezgelor.com` (or the return-path name Resend shows) | TXT | the SPF value Resend shows | |
| `_dmarc.bezgelor.com` | TXT | your DMARC policy, optional | |

The current records need attention before go day:

* The A record for `bezgelor.com` points to 137.66.53.231, where nothing answers. Replace it with
  `SERVER_IPV4`.
* The AAAA record for `bezgelor.com` points into another provider's address space. Replace it with the
  server's IPv6 address (shown in the Hetzner console), or delete it. A stale AAAA record can stop the
  certificate from being issued and keeps the site from answering over IPv6.

Lower the TTL of the A and AAAA records to 300 seconds at least one day before go day, if the registrar allows
it. Then a change takes effect within minutes. Caddy obtains the certificates only once the A record points
to the server. Until then the site is not reachable over HTTPS, and Caddy retries.

Mail: the sending domain is verified in Resend with the records its dashboard shows (Domains, bezgelor.com).
Mail is sent from `noreply@bezgelor.com`. Resend does not send from a domain it has not verified, so sign-up mail
waits until the domain is verified.

Check the records with `deploy/production/verify-dns.sh` (step 10). It needs the `dig` tool
(`apt-get install dnsutils`, or `brew install bind`) on your machine.

## 4. Order of work

Do the steps in this order. Each step says what it changes, so that you can stop after any of them.

Before step 1, the go decision in section 12 must be signed.

### Step 1. Create the server

Create the server in the Hetzner console (Cloud, project, Add Server), or with the `hcloud` command-line tool:

* Location: Falkenstein, Nuremberg or Helsinki.
* Image: **Debian 12**.
* Type: **CPX32** (section 1).
* SSH key: your operator key, uploaded beforehand. Password logins are off from the first boot.
* Cloud config: paste the contents of `deploy/production/cloud-init.yaml` from the checkout. It sets the time
  zone to UTC, installs the security updates, and turns off password logins.
* Name: `bezgelor-prod`.

With the command-line tool, from the checkout:

```bash
hcloud server create --name bezgelor-prod --type cpx32 --image debian-12 --location fsn1 \
  --ssh-key <your key name> --user-data-from-file deploy/production/cloud-init.yaml
hcloud server describe bezgelor-prod      # note the Public Net IPv4 and IPv6 addresses
```

Check that you can log in as root with your key, and nothing else:

```bash
ssh root@SERVER_IPV4 'uname -a; cat /etc/debian_version; apt-cache policy unattended-upgrades | head -3'
```

This changes nothing on the server beyond the first boot.

### Step 2. Hetzner Cloud Firewall (optional)

If you use the Hetzner Cloud Firewall, create it in the console with the rules from section 2, and apply it to
the server. Allow port 22 only from your own address. The ufw rules that provisioning sets are the second layer.

### Step 3. DNS

Set the records in section 3 with `SERVER_IPV4` and `SERVER_IPV6`. Set the Resend records as Resend shows them, but
press Verify in Resend only after step 8 starts. Then check the public records:

```bash
deploy/production/verify-dns.sh --ipv4 SERVER_IPV4 --ipv6 SERVER_IPV6 --domain bezgelor.com \
  --return-path send.bezgelor.com --dkim <DKIM name shown by Resend> --resolver 1.1.1.1
```

The A and AAAA checks pass as soon as the records are public. The mail checks pass when Resend's records are in.

### Step 4. Provision the server

From the checkout, with your key:

```bash
DOMAIN=bezgelor.com ACME_EMAIL=you@example.com deploy/deploy.sh --host SERVER_IPV4 provision
```

This copies `deploy/` to the server and runs `deploy/provision.sh` there. It installs Postgres 16, Caddy, mise
(for the Erlang and Elixir versions in `mise.toml`) and restic. It sets up the firewall (22, 80, 443), the
service users, the systemd units, the journal retention and the nightly backup timer. It creates the instance
`production` with fresh secrets, its database, the realm row and the website's host name. The firewall
opens 6600, 23115 and 24000 for the instance.

The time it takes has not been measured on a Hetzner server. It is safe to run again: each step checks before it
changes anything.

Check the instance's settings. The file is root-only and holds secrets; do not print it in a shared terminal:

```bash
ssh root@SERVER_IPV4 'grep -E "^(PHX_HOST|WORLD_PUBLIC_ADDRESS|INSTANCE_NAME|REALM_NAME|REALM_ID|WORLD_PORT|AUTH_PORT|REALM_PORT|PORT|API_PORT)=" /etc/bezgelor/production.env'
```

`WORLD_PUBLIC_ADDRESS` must be `SERVER_IPV4`. The release refuses to start if it is not an IPv4 address.

### Step 5. The mail key and the rest of the settings

On the server, edit `/etc/bezgelor/production.env`:

```bash
ssh root@SERVER_IPV4
nano /etc/bezgelor/production.env
```

* `RESEND_API_KEY`: set it to the key from Resend (Sending access, for bezgelor.com). The release refuses to start while it is empty.
* `DISCORD_INVITE_URL`: set it to the community's invite if there is one, or leave it unset. Unset hides every Discord link on the website.
* `DISCORD_CLIENT_ID` and `DISCORD_CLIENT_SECRET`: for Discord account linking in account settings, set both from the OAuth2 page of the community bot's existing Discord application (the client id and the client secret, never the bot token), and add `https://<PHX_HOST>/settings/discord/callback` under that page's Redirects. Leave both unset to hide the feature. See [design/discord-link.md](../design/discord-link.md).
* Leave `STOREFRONT_JOKES` and `INSTANCE_DEFAULT_ROLES` unset. The release refuses them on production, but they should not be there at all.

Settings do not take effect until the server is started, so nothing needs restarting yet.

### Step 6. Build and start the release

Tag the commit that goes live. The tag is the owner's decision; this example uses `v1.0.0`:

```bash
git tag -a v1.0.0 -m "Bezgelor 1.0.0" <commit>
git push origin v1.0.0
deploy/deploy.sh --host SERVER_IPV4 --dry-run deploy v1.0.0   # prints the commands; sends nothing
deploy/deploy.sh --host SERVER_IPV4 deploy v1.0.0
```

The server builds the release from the tagged tree (`git archive`; uncommitted changes are never deployed).
The first build installs Erlang and Elixir with mise and compiles Erlang, which takes a long time (allow one hour;
this has not been measured on the target server). The build runs at low priority.

The deploy then migrates the database, seeds the permissions, roles and the realm row, switches the release
to current, starts `bezgelor@production` and waits up to five minutes for `/health`. When it does not answer, the
previous release is restored and the command fails with the reason.

Check it:

```bash
deploy/deploy.sh --host SERVER_IPV4 --instance production status
ssh root@SERVER_IPV4 'curl -s http://127.0.0.1:4002/health | head -c 400; echo'
```

If the Caddy certificate is not yet issued, wait for DNS (step 3) and check `journalctl -u caddy -n 50`.

### Step 7. The owner's administrator account

Sign up on the website at `https://bezgelor.com/register` with the owner's address. The sign-up mail needs step 8,
so do step 8 first, or verify the account by hand afterwards (the database command is in
[self-hosting](../community/self-hosting/README.md)). Then make the account an administrator:

```bash
ssh root@SERVER_IPV4 bezgelor-release --instance production eval 'BezgelorDb.Release.grant_role("you@example.com", "Super Admin")'
```

Turn on 2-Step Verification for the account in the website's settings before using the admin pages.

### Step 8. Mail

In the Resend dashboard, press Verify for bezgelor.com once the records from step 3 are public. Then:

1. Sign up on the website with a test address you can read.
2. Check that the verification mail arrives, from `noreply@bezgelor.com`.
3. In the message headers, check that SPF and DKIM pass.

If the mail does not arrive: check the Resend dashboard's logs for the message, then `journalctl -u bezgelor@production`
for an error from the mailer. A failed key shows there.

### Step 9. Backups

The nightly dump runs from the timer `bezgelor-backup@production.timer` (03:30 UTC, within 15 minutes). Each good
dump is copied off the server by `bezgelor-offsite`, which uses restic over the S3 API of your store. restic
encrypts the copy and keeps 7 daily and 4 weekly snapshots.

**Create the repository password first, and keep a copy of it outside the server.** Without it the copies cannot
be read, and nothing can recover it. Store it in your password manager before going on.

```bash
ssh root@SERVER_IPV4
umask 077
openssl rand -base64 48 > /etc/bezgelor/restic.pass
chown root:root /etc/bezgelor/restic.pass && chmod 0600 /etc/bezgelor/restic.pass
cat /etc/bezgelor/restic.pass          # copy it into your password manager now, then clear the terminal
```

Create the vaults3 bucket and an access key pair that can only use that bucket, in vaults3. Then on the server:

```bash
cd /root/bezgelor-deploy                # the copy of deploy/ that provisioning made
install -m 0600 -o root -g root production/offsite.env.example /etc/bezgelor/offsite.env
nano /etc/bezgelor/offsite.env          # the endpoint, the bucket, the prefix and the key pair (TODO values: vaults3)
install -m 0644 -o root -g root production/backup.env.example /etc/bezgelor/backup.env
bezgelor-offsite init                   # creates the repository; safe to run again
bezgelor-backup --instance production dump      # a dump now, copied off the server
bezgelor-offsite list
bezgelor-offsite verify production      # restores the newest copy into a scratch database and counts it
systemctl list-timers 'bezgelor-*'      # the nightly dump and the health check are scheduled
```

`verify` prints the restored tables, the latest migration and the account count. The restore is a test only: it
uses a scratch database and drops it afterwards.

### Step 10. The checks from outside

From your machine, after the site answers over HTTPS:

```bash
deploy/production/verify-dns.sh --ipv4 SERVER_IPV4 --ipv6 SERVER_IPV6 --domain bezgelor.com \
  --return-path send.bezgelor.com --dkim <DKIM name shown by Resend> --resolver 1.1.1.1

SMOKE_EMAIL=smoke@example.com SMOKE_PASSWORD='the password' \
  deploy/production/smoke-test.sh --host bezgelor.com --ssh root@SERVER_IPV4
```

The smoke test checks the website and its HTTPS redirect, the Field Kit and the Linux installer downloads, the
three game ports and the closed ones, the server's own `/health` through SSH, and one login through the bot kit
(in `tools/botkit`) with the smoke account. Create the smoke account on the website with an address that is
not the owner's, verify it with the link in its sign-up mail (an unverified account cannot log in), and use it
only for these checks. It is a player account on the live server.

Then one real test with a WildStar client, on a Windows machine with the client installed, from the client folder:

```
WildStar64.exe /auth bezgelor.com /authNc bezgelor.com /lang en /patcher bezgelor.com /SettingsKey WildStar /realmDataCenterId 9
```

Log in with the smoke account, pick the realm, make a character, enter the world, and log out. Record
the client version and the date. This test is what the smoke test cannot replace (section 11, item 1).

### Step 11. Announce

The announcement is the owner's. Before it goes out:

* The website's news and the release notes show the release. `apps/bezgelor_world/priv/release_notes.json` must have
  the entry for this version (the release notes are a separate change; see [CONTRIBUTING.md](../../CONTRIBUTING.md)).
* The Discord invite on the website is the one set in step 5 (or hidden, if unset).
* Players are told the address for the client and the realm name (`Bezgelor`).

## 5. Rollback

The first go-live is the first deploy to production. Before it, there is no player data on the server, only the
owner's and the smoke accounts. Rolling back is therefore simple:

| Problem | What to do |
|---|---|
| The release does not answer `/health` after deploy | The deploy restores the previous release by itself and reports why. If there was no previous release, run `deploy/deploy.sh --host SERVER_IPV4 --instance production status` and read the journal: `journalctl -u bezgelor@production -n 200` |
| A release is bad after it started serving | `deploy/deploy.sh --host SERVER_IPV4 --instance production rollback`. This makes the previous release current again. Migrations are not undone (section 6, "Restore a backup", when a migration cannot be run backwards) |
| The DNS records are wrong | Set them back to the values in section 3, or correct them. Changes take effect within the TTL |
| Mail does not send | The site still runs. Fix the key in `/etc/bezgelor/production.env`, then `systemctl restart bezgelor@production` |
| Provisioning failed partway | Run `deploy/deploy.sh --host SERVER_IPV4 provision` again: every step checks first. If the server is in a state you cannot explain, delete it and go back to step 1 |
| Abandon the go-live | Delete the server in the Hetzner console (or `hcloud server delete bezgelor-prod`), which stops the billing. Set the DNS records back. The off-server copies stay in the bucket until you delete them |

## 6. Day two

### Deploy a new release

Tag the commit, then deploy it. The checks in step 6 apply again:

```bash
git tag -a v1.0.1 -m "Bezgelor 1.0.1" <commit> && git push origin v1.0.1
deploy/deploy.sh --host SERVER_IPV4 deploy v1.0.1
```

Players are disconnected while the instance restarts, and the deploy says so in its output. Announce a
deploy in advance when players are on.

### Rotate secrets

| Secret | Where | How |
|---|---|---|
| `SECRET_KEY_BASE` | `/etc/bezgelor/production.env` | Generate a new value (`openssl rand -base64 48`), set it, then `systemctl restart bezgelor@production`. Every signed-in user is signed out; that is intended |
| `RESEND_API_KEY` | the same file | Create the new key in Resend, set it, restart. Then delete the old key in Resend |
| `CLOAK_KEY` | the same file | Rotate it as [portal_production_checklist.md](../portal_production_checklist.md) describes (the new key becomes the default, the old one stays to read, then the 2-Step Verification secrets are re-encrypted). Do not change the value alone: the stored secrets can no longer be read |
| The restic password | `/etc/bezgelor/restic.pass` | `restic key add`, then `restic key remove` for the old one, both run in the environment of the snippet in section 6, "Restore a backup". Update your password manager |
| The vaults3 key pair | `/etc/bezgelor/offsite.env` | Create a new key pair in vaults3, set it, run `bezgelor-offsite list`, then delete the old pair in vaults3 |

### Restore a backup

Local dumps are kept 14 days, at least 3. The off-server copies are kept 7 daily and 4 weekly.

To restore the newest off-server copy onto the server:

```bash
ssh root@SERVER_IPV4
systemctl stop bezgelor@production                                   # the restore refuses while it runs
dump="$(bezgelor-offsite fetch production /root/restore)"            # downloads the newest dump
bezgelor-backup --instance production restore "$dump" --yes         # keeps a dump of the current database first
systemctl start bezgelor@production
curl -s http://127.0.0.1:4002/health | head -c 300; echo
```

To restore an older copy, list the snapshots with `bezgelor-offsite list`. To run restic by hand, load the repository
settings first (the same variables `bezgelor-offsite` uses):

```bash
set -a; . /etc/bezgelor/offsite.env; set +a
export RESTIC_REPOSITORY="s3:$OFFSITE_S3_ENDPOINT/$OFFSITE_S3_BUCKET/${OFFSITE_S3_PREFIX:-bezgelor}"
export RESTIC_PASSWORD_FILE
restic restore SNAPSHOT_ID --target /root/restore       # SNAPSHOT_ID from the list, or: latest
```

Then restore the dump under `/root/restore` as above (the path in the snapshot is the path of the dump on the server).

Restoring a database from another server needs that server's `CLOAK_KEY` (section 6, "Rotate secrets").
[README.md](README.md#5-backups) explains `bezgelor-backup` in more detail.

### Read the logs

| What | Command |
|---|---|
| The game server | `journalctl -u bezgelor@production -f` |
| The health checks (every minute) | `journalctl -u bezgelor-health@production -n 100` |
| The nightly dump and its copy | `journalctl -u bezgelor-backup@production -n 100` |
| The website's access log | `tail -f /var/log/caddy/bezgelor.com.log` |
| Certificates | `journalctl -u caddy -n 100` |

Log lines can carry players' IP addresses. Keep the journal retention set by provisioning (30 days, 4 GB at most),
and do not paste logs into public places without removing them.

### Check the health of the server

```bash
bezgelor-health --instance production       # one check now: prints ok, degraded or down
bezgelor-release --instance production status
df -h /                                     # the disk: dumps, releases and logs share it
```

### Reboot after a security update

Security updates install themselves. When one needs a reboot, the file `/var/run/reboot-required` exists. Reboot
in a quiet hour, after an announcement. The game server stops cleanly on shutdown (players are told and logged
out), and it starts again with the system.

```bash
ssh root@SERVER_IPV4 'cat /var/run/reboot-required 2>/dev/null; reboot'
```

Then run the smoke test (step 10) again.

## 7. Alerts

The health checks write to the journal and `bezgelor-notify` sends every change of state, and any failed backup
or restore test, to the destinations in `/etc/bezgelor/notify.env` (an ntfy topic, a Discord webhook or a JSON
webhook; see [README.md](README.md#6-health-and-alerts)). Install the file from
[`deploy/production/notify.env.example`](../../deploy/production/notify.env.example) with mode 0600, fill in
one destination, and test it with `bezgelor-notify degraded ok "test alert"`. Until a destination is set the
journal is the only record: check `journalctl -u bezgelor-health@production` each morning, or decide before
go day that this is acceptable.

## 8. Rehearsal record

The release, the tools and the checks in this runbook were rehearsed on 2026-10-25 on a Linux machine with no
network access, Debian 13 and PostgreSQL 17, using `deploy/test/rehearse-release.sh` with the commit that adds this
page. The run built the release (the portal's assets were not built, because the build needs the network), and
then passed all 38 checks:

* the refusals at start: no `PHX_HOST`, no `RESEND_API_KEY`, no `WORLD_PUBLIC_ADDRESS`, a bad
  `CHAT_LOG_RETENTION_DAYS`; tester roles on production (the world server refuses to start); the joke store on
  production (refused), with a positive control on the testing label for each;
* migrations, and the seeds twice (the second run changes nothing), with the realm row written;
* the start with production settings: `/health` reports `ok` with the realm `Bezgelor` on `production`; ports 6600,
  23115 and 24000 answer;
* the website answers 200; the Field Kit zip and the Linux installer are served from the release, the installer
  with the request's host;
* `deploy/production/smoke-test.sh` passes, including one login through the bot kit, which reads the realm list;
* a dump with `pg_dump`, a read of its table of contents, and a restore into a scratch database with the same
  accounts;
* a stop with SIGTERM, as the unit sends it: the server exits within 2 to 5 seconds, and it starts again on the same
  database.

The rehearsal does not replace the checks in the next table. Its database is PostgreSQL 17, not 16, and its operating
system is not Debian 12: the server's versions are the ones `provision.sh` installs.

Not rehearsed, and why:

| Step | Reason | The one command to test it on go day |
|---|---|---|
| Provisioning a Hetzner server (apt repositories, Caddy, ufw, systemd units) | Needs a real server | `deploy/deploy.sh --host SERVER_IPV4 provision`, then `ssh root@SERVER_IPV4 'systemctl is-active postgresql caddy'` |
| Certificate issue (Let's Encrypt) | Needs the public DNS and port 80 | `curl -sI https://bezgelor.com/ \| head -n1` (expect `HTTP/2 200`) |
| DNS records | Needs the registrar | `deploy/production/verify-dns.sh --ipv4 SERVER_IPV4 --ipv6 SERVER_IPV6` |
| Mail through Resend | Needs the Resend account and the verified domain | Sign-up with a test address (step 8) |
| The off-server copy to vaults3 | Needs the bucket and the keys | `bezgelor-offsite put` on a dump, then `bezgelor-offsite verify production` |
| The real WildStar client and the `/patcher` address | Needs the client on Windows | The client command line in step 10 |
| The Erlang build on the target server | Needs the target | Step 6, timed |

## 9. Ports used by the tools, for reference

| Tool | Where it runs | Changes |
|---|---|---|
| `deploy/deploy.sh` | Your machine | Over SSH to the server, as root |
| `deploy/provision.sh` | The server (copied by deploy.sh) | Packages, users, units, firewall, Caddy, the first instance |
| `bezgelor-release`, `bezgelor-instance`, `bezgelor-backup`, `bezgelor-offsite`, `bezgelor-health` | The server (`/usr/local/sbin`) | Releases, settings, dumps, copies, health |
| `deploy/production/smoke-test.sh`, `verify-dns.sh` | Your machine | Reads only |

## 10. Go decision

Sign this before step 1. Each line is a decision or a fact that must be true on the day.

- [ ] The server type and location are chosen: CPX32 in fsn1, nbg1 or hel1 (or CPX31 in ash or hil, if most players are in North America). The cost (section 1) is accepted.
- [ ] The Hetzner account can pay for the server, and the invoice details are right.
- [ ] Resend: the account exists, the plan's price is checked, bezgelor.com is added as a sending domain, and a key with sending access is ready.
- [ ] vaults3: the bucket, the endpoint and an access key pair limited to the bucket exist, and their price is known.
- [ ] The restic repository password will be stored in the owner's password manager before the first dump.
- [ ] Registrar access is available on the day. The TTL of the A and AAAA records was lowered a day before.
- [ ] The release tag (for example `v1.0.0`) is chosen, and its commit has passed the test suites.
- [ ] The Discord invite is decided (set, or none).
- [ ] The alert destination is decided, or the journal-only setup is accepted (section 7).
- [ ] The open items in section 11 are accepted, or their fixes are done.
- [ ] A time window is agreed with the people who will be told about it, and the announcement text is approved.

Signed: ______________________   Date: ____________

## 11. Open items

These are known gaps. Each one has a stated effect.

1. **The client's `/patcher` address.** The client is started with `/patcher bezgelor.com`. The repository has no
   patch server, and whether the stock client needs anything from that host on ports 80 or 443 to log in is not
   verified here. Test it with a real client (step 10) before the announcement. If the client fails at that step,
   record what it shows and stop: the fix is a code change, not a setting.
2. **No alert destination chosen.** The notifier is built (bezgelor-notify); the destination (ntfy, Discord or a webhook) is the owner decision. See section 7.
3. **Off-server copies depend on vaults3 values that are not in this repository** (the endpoint, the bucket, the
   key pair). They are placeholders in `offsite.env.example`, and the bucket name is refused until it is set.
4. **Hetzner's own backups are optional and not set up by this runbook.**
5. **The mail sender is fixed to `noreply@bezgelor.com`** in the portal's mailer and notifier. That is the domain
   of this go-live; a different domain needs a code change.
6. **The first build is not timed on a Hetzner server.** Allow an hour for the Erlang compile, and record the time.
7. **A dependency has a published advisory.** `earmark` 1.4.49 is retired, and the lock file lists the advisory
   EEF-CVE-2026-48591 (stored XSS through attribute values). The portal uses it only at compile time, to render the
   repository's own documentation, so no user input reaches it. Upgrade or replace it before the go-live if the
   upgrade is quick, or schedule it as the first change after go-live.
8. **Provisioning on Debian 12 has not been run.** `provision.sh` accepts Debian 12 and Ubuntu 24.04, and its
   repositories are the same for both, but no Debian 12 server has been provisioned with it. The first provisioning
   is the test; the step 4 checks show what it set up.
9. **The Erlang cookie is generated into the release when it is built**, so a copy of the release carries it. It is
   used only for the loopback Erlang distribution (`bezgelor-release remote`). Keep `/opt/bezgelor` root-owned, as
   provisioning sets it.
