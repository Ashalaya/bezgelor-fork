"""Unit tests for discord_testers.py, the Discord role to PTR tester sync.

    python3 -m unittest discover -s tools/community/discord_testers -p 'test_*.py'   (from the repository root)

Discord is a fake HTTP layer (`FakeDiscord`) and the Bezgelor side a fake store (`FakeStore`), so nothing here
opens a connection or runs `bezgelor-release`. The `ReleaseStore` tests check the command it would run, with a
fake runner.
"""
import contextlib
import importlib.util
import io
import json
import os
import stat
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location('discord_testers', os.path.join(HERE, 'discord_testers.py'))
dt = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(dt)

TOKEN = 'FAKE.t0ken-never-printed.xyz'
GUILD = '1000'
ROLE = '2000'
PTR = 2
OWNER = 1


class FakeDiscord:
    """The members endpoint over a list of (user id, [role ids]), paged by `limit` and `after`. `throttle` 429s
    the first N requests."""

    def __init__(self, members, throttle=0, status=200):
        self.members = sorted(members, key=lambda m: int(m[0]))
        self.throttle = throttle
        self.status = status
        self.requests = []

    def __call__(self, method, url, headers):
        self.requests.append((method, url, dict(headers)))
        if self.throttle > 0:
            self.throttle -= 1
            return 429, {'Retry-After': '1.5'}, json.dumps({'retry_after': 1.5, 'global': False}).encode()
        if method in ('PUT', 'DELETE'):
            return self._role_write(method, url)
        if self.status != 200:
            return self.status, {}, json.dumps({'message': '401: Unauthorized', 'code': 0}).encode()
        from urllib.parse import parse_qs, urlparse
        q = parse_qs(urlparse(url).query)
        limit = int(q['limit'][0])
        after = int(q.get('after', ['0'])[0])
        page = [m for m in self.members if int(m[0]) > after][:limit]
        body = [{'user': {'id': uid, 'username': 'name-' + uid}, 'roles': roles} for uid, roles in page]
        return 200, {}, json.dumps(body).encode()

    # PUT/DELETE /guilds/{guild}/members/{user}/roles/{role}: 204, or `write_status` (403 without Manage Roles
    # or with the bot's role below the one it edits).
    write_status = 204

    def _role_write(self, method, url):
        from urllib.parse import urlparse
        parts = urlparse(url).path.split('/')
        user, role = parts[-3], parts[-1]
        if self.write_status != 204:
            return self.write_status, {}, json.dumps({'message': 'Missing Permissions', 'code': 50013}).encode()
        for i, (uid, roles) in enumerate(self.members):
            if uid == user:
                roles = [r for r in roles if r != role] + ([role] if method == 'PUT' else [])
                self.members[i] = (uid, roles)
        return 204, {}, b''

    def writes(self):
        return [(m, u) for m, u, _ in self.requests if m in ('PUT', 'DELETE')]


class FakeStore:
    """The Bezgelor side: linked accounts, the role's assignments and the protected accounts."""

    def __init__(self, linked=(), holders=(), staff=(), role=True, role_staff_keys=(), realm_id=1,
                 label='production', live_linked=None):
        self.linked = [{'id': a, 'discord_id': d} for a, d in linked]
        # The accounts that get the Linked role: linked, not deleted, not banned, badge shown (the store's
        # query decides; the fake takes the answer). Defaults to every linked account.
        self.live_linked = ([{'id': a, 'discord_id': d} for a, d in live_linked] if live_linked is not None
                            else list(self.linked))
        self.holders = [{'account_id': a, 'realm_id': r, 'assigned_by': b} for a, r, b in holders]
        self.staff = list(staff)
        self.role = {'id': 9, 'name': 'PTR Tester', 'protected': False,
                     'staff_keys': list(role_staff_keys)} if role else None
        self.realm_id = realm_id
        self.label = label
        self.applied = []

    def snapshot(self):
        return {'role': self.role, 'linked': self.linked, 'holders': list(self.holders), 'staff_ids': self.staff,
                'realm_id': self.realm_id, 'label': self.label, 'owner_exists': True}

    def linked_snapshot(self):
        live = {a['id'] for a in self.live_linked}
        return {'linked': list(self.live_linked), 'unqualified': [a for a in self.linked if a['id'] not in live]}

    def apply(self, grants, revokes):
        self.applied.append((sorted(grants), sorted(revokes)))
        for a in grants:
            self.holders.append({'account_id': a, 'realm_id': PTR, 'assigned_by': None})
        self.holders = [h for h in self.holders if h['account_id'] not in revokes]
        return {'granted': sorted(grants), 'revoked': sorted(revokes)}


def write_env(dirpath, mode=0o600, **extra):
    values = {'DISCORD_BOT_TOKEN': TOKEN, 'DISCORD_GUILD_ID': GUILD, 'DISCORD_TESTER_ROLE_ID': ROLE,
              'BEZGELOR_PTR_REALM_ID': str(PTR), 'BEZGELOR_OWNER_ACCOUNT_ID': str(OWNER)}
    values.update(extra)
    path = os.path.join(dirpath, 'discord-testers.env')
    with open(path, 'w') as f:
        f.write('# comment\n')
        for k, v in values.items():
            f.write(f'{k}={v}\n')
    os.chmod(path, mode)
    return path


class SyncCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env = write_env(self.tmp.name)
        self.sleeps = []

    def tearDown(self):
        self.tmp.cleanup()

    def run_sync(self, discord, store, *args, env=None):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = dt.main(['--env-file', env or self.env, *args],
                           http=discord, store_factory=lambda cfg: store, sleep=self.sleeps.append)
        return code, out.getvalue(), err.getvalue()


class GrantRevoke(SyncCase):
    def test_dry_run_is_the_default_and_changes_nothing(self):
        store = FakeStore(linked=[(10, '501')])
        code, out, _ = self.run_sync(FakeDiscord([('501', [ROLE])]), store)
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [])
        self.assertIn('+ grant  account 10', out)
        self.assertIn('--apply', out)

    def test_grant_a_linked_member_with_the_role(self):
        store = FakeStore(linked=[(10, '501'), (11, '502')])
        code, out, _ = self.run_sync(FakeDiscord([('501', [ROLE]), ('502', ['other'])]), store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [([10], [])])

    def test_revoke_when_the_role_is_gone(self):
        store = FakeStore(linked=[(10, '501'), (11, '502')], holders=[(10, PTR, None), (11, PTR, None)])
        code, out, _ = self.run_sync(FakeDiscord([('501', [ROLE]), ('502', [])]), store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [([], [11])])
        self.assertIn('- revoke account 11', out)

    def test_revoke_when_the_account_is_unlinked_from_discord(self):
        store = FakeStore(linked=[(10, '501')], holders=[(10, PTR, None), (12, PTR, None)])
        code, _, _ = self.run_sync(FakeDiscord([('501', [ROLE])]), store, '--apply')
        self.assertEqual(store.applied, [([], [12])])

    def test_idempotent(self):
        store = FakeStore(linked=[(10, '501'), (11, '502')], holders=[(11, PTR, None)])
        discord = FakeDiscord([('501', [ROLE])])
        self.run_sync(discord, store, '--apply')
        code, out, _ = self.run_sync(discord, store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [([10], [11])])
        self.assertIn('No changes', out)

    def test_never_revokes_a_hand_assignment(self):
        # Given in the admin pages (assigned_by set) or for every realm (realm_id nil): not ours.
        store = FakeStore(linked=[(10, '501'), (11, '502')], holders=[(10, PTR, 77), (11, None, None)])
        code, out, _ = self.run_sync(FakeDiscord([('900', [ROLE])]), store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [])
        self.assertIn('2 held by hand', out)

    def test_hand_assignment_counts_as_held_so_no_second_grant(self):
        store = FakeStore(linked=[(10, '501')], holders=[(10, None, 77)])
        code, out, _ = self.run_sync(FakeDiscord([('501', [ROLE])]), store, '--apply')
        self.assertEqual(store.applied, [])

    def test_never_revokes_owner_or_staff(self):
        store = FakeStore(linked=[(OWNER, '501'), (20, '502'), (21, '503')],
                          holders=[(OWNER, PTR, None), (20, PTR, None), (21, PTR, None)], staff=[20])
        code, out, _ = self.run_sync(FakeDiscord([('900', [ROLE])]), store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [([], [21])])
        self.assertIn('2 kept (owner or staff)', out)


class Safety(SyncCase):
    def test_refuses_more_than_the_limit(self):
        members = [(str(500 + i), [ROLE]) for i in range(30)]
        store = FakeStore(linked=[(100 + i, str(500 + i)) for i in range(30)])
        code, out, err = self.run_sync(FakeDiscord(members), store, '--apply')
        self.assertEqual(code, 1)
        self.assertEqual(store.applied, [])
        self.assertIn('--force-large', err)

    def test_limit_is_configurable_and_force_large_overrides(self):
        members = [(str(500 + i), [ROLE]) for i in range(30)]
        store = FakeStore(linked=[(100 + i, str(500 + i)) for i in range(30)])
        code, _, _ = self.run_sync(FakeDiscord(members), store, '--apply', '--max-changes', '5')
        self.assertEqual(code, 1)
        code, _, _ = self.run_sync(FakeDiscord(members), store, '--apply', '--force-large')
        self.assertEqual(code, 0)
        self.assertEqual(len(store.applied[0][0]), 30)

    def test_refuses_when_discord_shows_nobody_but_accounts_hold_the_marker(self):
        store = FakeStore(linked=[(10, '501')], holders=[(10, PTR, None)])
        code, out, err = self.run_sync(FakeDiscord([('501', [])]), store, '--apply', '--force-large')
        self.assertEqual(code, 1)
        self.assertEqual(store.applied, [])
        self.assertIn('zero members', err)

    def test_zero_members_and_no_marker_is_fine(self):
        store = FakeStore(linked=[(10, '501')])
        code, out, _ = self.run_sync(FakeDiscord([]), store, '--apply')
        self.assertEqual(code, 0)

    def test_refuses_a_role_with_staff_permissions(self):
        store = FakeStore(linked=[(10, '501')], role_staff_keys=['users.ban'])
        code, _, err = self.run_sync(FakeDiscord([('501', [ROLE])]), store, '--apply')
        self.assertEqual(code, 1)
        self.assertEqual(store.applied, [])
        self.assertIn('staff', err)

    def test_refuses_when_the_role_does_not_exist(self):
        store = FakeStore(linked=[(10, '501')], role=False)
        code, _, err = self.run_sync(FakeDiscord([('501', [ROLE])]), store, '--apply')
        self.assertEqual(code, 1)
        self.assertIn('does not exist', err)

    def test_refuses_when_the_ptr_realm_is_this_instance(self):
        # The assignment would then count on production: tester tools on the live server.
        store = FakeStore(linked=[(10, '501')], realm_id=PTR)
        code, _, err = self.run_sync(FakeDiscord([('501', [ROLE])]), store, '--apply')
        self.assertEqual(code, 1)
        self.assertEqual(store.applied, [])

    def test_refuses_an_env_file_others_can_read(self):
        env = write_env(self.tmp.name, mode=0o644)
        code, _, err = self.run_sync(FakeDiscord([]), FakeStore(), env=env)
        self.assertEqual(code, 2)
        self.assertIn('600', err)

    def test_discord_error_changes_nothing(self):
        store = FakeStore(linked=[(10, '501')], holders=[(10, PTR, None)])
        code, out, err = self.run_sync(FakeDiscord([], status=403), store, '--apply')
        self.assertEqual(code, 2)
        self.assertEqual(store.applied, [])


class Members(SyncCase):
    def test_unlinked_members_are_counted_not_named(self):
        store = FakeStore(linked=[(10, '501')])
        code, out, err = self.run_sync(FakeDiscord([('501', [ROLE]), ('777', [ROLE]), ('778', [ROLE])]), store)
        self.assertIn('2 not linked', out)
        self.assertNotIn('777', out + err)
        self.assertNotIn('name-', out + err)

    def test_verbose_prints_discord_ids_never_names(self):
        store = FakeStore(linked=[(10, '501')])
        code, out, err = self.run_sync(FakeDiscord([('501', [ROLE]), ('777', [ROLE])]), store, '--verbose')
        self.assertIn('777', out)
        self.assertNotIn('name-', out + err)

    def test_pagination(self):
        members = [(str(10_000 + i), [ROLE] if i % 2 else []) for i in range(2500)]
        discord = FakeDiscord(members)
        client = dt.DiscordClient(TOKEN, http=discord, sleep=self.sleeps.append)
        ids = client.members_with_role(GUILD, ROLE)
        self.assertEqual(len(ids), 1250)
        self.assertEqual(len(discord.requests), 3)
        self.assertIn('after=10999', discord.requests[1][1])

    def test_rate_limit_waits_and_retries(self):
        discord = FakeDiscord([('501', [ROLE])], throttle=2)
        client = dt.DiscordClient(TOKEN, http=discord, sleep=self.sleeps.append)
        self.assertEqual(client.members_with_role(GUILD, ROLE), {'501'})
        self.assertEqual(self.sleeps, [1.5, 1.5])

    def test_rate_limit_gives_up_eventually(self):
        discord = FakeDiscord([('501', [ROLE])], throttle=100)
        client = dt.DiscordClient(TOKEN, http=discord, sleep=self.sleeps.append)
        with self.assertRaises(dt.DiscordError):
            client.members_with_role(GUILD, ROLE)

    def test_requests_are_read_only_with_bot_auth(self):
        discord = FakeDiscord([('501', [ROLE])])
        dt.DiscordClient(TOKEN, http=discord, sleep=self.sleeps.append).members_with_role(GUILD, ROLE)
        method, url, headers = discord.requests[0]
        self.assertEqual(method, 'GET')
        self.assertTrue(url.startswith(f'https://discord.com/api/v10/guilds/{GUILD}/members?'))
        self.assertEqual(headers['Authorization'], 'Bot ' + TOKEN)


class TokenNeverPrinted(SyncCase):
    def test_token_absent_from_every_output(self):
        cases = [
            (FakeDiscord([('501', [ROLE]), ('777', [ROLE])]), FakeStore(linked=[(10, '501')]), ['--verbose']),
            (FakeDiscord([('501', [ROLE])]), FakeStore(linked=[(10, '501')]), ['--apply', '--verbose']),
            (FakeDiscord([], status=401), FakeStore(), ['--verbose']),
            (FakeDiscord([], throttle=100), FakeStore(), ['--verbose']),
            (FakeDiscord([('501', [])]), FakeStore(linked=[(10, '501')], holders=[(10, PTR, None)]), ['--apply']),
        ]
        for discord, store, args in cases:
            code, out, err = self.run_sync(discord, store, *args)
            self.assertNotIn(TOKEN, out + err)
            self.assertNotIn('t0ken', out + err)

    def test_config_repr_hides_the_token(self):
        cfg = dt.load_config(self.env)
        self.assertNotIn(TOKEN, repr(cfg))
        self.assertNotIn(TOKEN, str(cfg))


LINKED = '3000'


class LinkedCase(SyncCase):
    """The Linked role: Discord members whose id is on a live account with the badge shown hold it."""

    def setUp(self):
        super().setUp()
        self.env = write_env(self.tmp.name, DISCORD_LINKED_ROLE_ID=LINKED)


class LinkedRole(LinkedCase):
    def test_dry_run_adds_nothing(self):
        discord = FakeDiscord([('501', []), ('502', [])])
        code, out, _ = self.run_sync(discord, FakeStore(linked=[(10, '501')]))
        self.assertEqual(code, 0)
        self.assertEqual(discord.writes(), [])
        self.assertIn('+ linked role  account 10', out)

    def test_adds_the_role_to_a_linked_member(self):
        discord = FakeDiscord([('501', []), ('502', [])])
        code, out, _ = self.run_sync(discord, FakeStore(linked=[(10, '501')]), '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(discord.writes(),
                         [('PUT', f'https://discord.com/api/v10/guilds/{GUILD}/members/501/roles/{LINKED}')])

    def test_removes_the_role_from_members_who_no_longer_qualify(self):
        # 502 unlinked (or deleted, banned, badge hidden: the store leaves them out); 503 never linked.
        discord = FakeDiscord([('501', [LINKED]), ('502', [LINKED]), ('503', [LINKED])])
        store = FakeStore(linked=[(10, '501'), (11, '502')], live_linked=[(10, '501')])
        code, out, _ = self.run_sync(discord, store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(sorted(discord.writes()),
                         [('DELETE', f'https://discord.com/api/v10/guilds/{GUILD}/members/502/roles/{LINKED}'),
                          ('DELETE', f'https://discord.com/api/v10/guilds/{GUILD}/members/503/roles/{LINKED}')])
        self.assertIn('- linked role  account 11', out)
        self.assertIn('- linked role  (no linked account)', out)

    def test_idempotent(self):
        discord = FakeDiscord([('501', []), ('502', [LINKED])])
        store = FakeStore(linked=[(10, '501')])
        self.run_sync(discord, store, '--apply')
        n = len(discord.writes())
        code, out, _ = self.run_sync(discord, store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(len(discord.writes()), n)
        self.assertIn('Linked role: no changes', out)

    def test_a_linked_account_not_in_the_guild_is_left_alone(self):
        discord = FakeDiscord([('501', [])])
        code, _, _ = self.run_sync(discord, FakeStore(linked=[(10, '501'), (11, '999')]), '--apply')
        self.assertEqual([u.split('/')[-3] for _, u in discord.writes()], ['501'])

    def test_role_writes_carry_an_audit_log_reason_and_bot_auth(self):
        discord = FakeDiscord([('501', [])])
        self.run_sync(discord, FakeStore(linked=[(10, '501')]), '--apply')
        method, url, headers = [r for r in discord.requests if r[0] == 'PUT'][0]
        self.assertEqual(headers['Authorization'], 'Bot ' + TOKEN)
        self.assertEqual(headers['X-Audit-Log-Reason'], 'Bezgelor linked account sync')

    def test_without_the_linked_role_id_the_linked_job_does_not_run(self):
        env = write_env(self.tmp.name)
        discord = FakeDiscord([('501', [])])
        store = FakeStore(linked=[(10, '501')])
        store.linked_snapshot = None  # would fail if called
        code, out, _ = self.run_sync(discord, store, '--apply', env=env)
        self.assertEqual(code, 0)
        self.assertEqual(discord.writes(), [])
        self.assertNotIn('Linked role', out)

    def test_tester_sync_still_runs_beside_it(self):
        discord = FakeDiscord([('501', [ROLE])])
        store = FakeStore(linked=[(10, '501')])
        code, _, _ = self.run_sync(discord, store, '--apply')
        self.assertEqual(code, 0)
        self.assertEqual(store.applied, [([10], [])])
        self.assertEqual(len(discord.writes()), 1)


class LinkedSafety(LinkedCase):
    def test_refuses_more_than_the_limit(self):
        members = [(str(500 + i), []) for i in range(30)]
        discord = FakeDiscord(members)
        store = FakeStore(linked=[(100 + i, str(500 + i)) for i in range(30)])
        code, _, err = self.run_sync(discord, store, '--apply')
        self.assertEqual(code, 1)
        self.assertEqual(discord.writes(), [])
        self.assertIn('--force-large', err)

    def test_refuses_when_discord_shows_nobody_with_the_role_but_many_qualify(self):
        members = [(str(500 + i), []) for i in range(30)]
        discord = FakeDiscord(members)
        store = FakeStore(linked=[(100 + i, str(500 + i)) for i in range(30)])
        code, _, err = self.run_sync(discord, store, '--apply', '--max-changes', '40')
        self.assertEqual(code, 1)
        self.assertEqual(discord.writes(), [])
        self.assertIn('nobody holds the Linked role', err)

    def test_force_large_allows_the_first_run(self):
        members = [(str(500 + i), []) for i in range(30)]
        discord = FakeDiscord(members)
        store = FakeStore(linked=[(100 + i, str(500 + i)) for i in range(30)])
        code, _, _ = self.run_sync(discord, store, '--apply', '--force-large')
        self.assertEqual(code, 0)
        self.assertEqual(len(discord.writes()), 30)

    def test_refuses_when_the_database_shows_nobody_while_members_hold_the_role(self):
        discord = FakeDiscord([('501', [LINKED]), ('502', [LINKED])])
        store = FakeStore(linked=[(10, '501')], live_linked=[])
        code, _, err = self.run_sync(discord, store, '--apply', '--force-large')
        self.assertEqual(code, 1)
        self.assertEqual(discord.writes(), [])
        self.assertIn('no account qualifies', err)

    def test_a_write_refused_by_discord_stops_with_exit_2(self):
        discord = FakeDiscord([('501', []), ('502', []), ('503', [LINKED])])
        discord.write_status = 403
        store = FakeStore(linked=[(10, '501'), (11, '502'), (12, '503')])
        code, _, err = self.run_sync(discord, store, '--apply')
        self.assertEqual(code, 2)
        self.assertIn('Manage Roles', err)
        self.assertEqual(len(discord.writes()), 1)

    def test_the_linked_role_cannot_be_the_tester_role(self):
        env = write_env(self.tmp.name, DISCORD_LINKED_ROLE_ID=ROLE)
        code, _, err = self.run_sync(FakeDiscord([]), FakeStore(), env=env)
        self.assertEqual(code, 2)
        self.assertIn('DISCORD_LINKED_ROLE_ID', err)

    def test_a_tester_refusal_does_not_stop_the_linked_role(self):
        # The tester role does not exist: that job refuses (exit 1); the Linked role is still kept.
        discord = FakeDiscord([('501', [])])
        code, _, err = self.run_sync(discord, FakeStore(linked=[(10, '501')], role=False), '--apply')
        self.assertEqual(code, 1)
        self.assertIn('does not exist', err)
        self.assertEqual(len(discord.writes()), 1)


class LinkedPrivacy(LinkedCase):
    def test_discord_ids_only_with_verbose_and_never_names_or_the_token(self):
        discord = FakeDiscord([('501', []), ('777', [LINKED])])
        store = FakeStore(linked=[(10, '501')])
        code, out, err = self.run_sync(discord, store, '--apply')
        self.assertNotIn('501', out + err)
        self.assertNotIn('777', out + err)
        discord = FakeDiscord([('501', []), ('777', [LINKED])])
        code, out, err = self.run_sync(discord, store, '--apply', '--verbose')
        self.assertIn('discord id 501', out)
        self.assertIn('discord id 777', out)
        for text in (out, err):
            self.assertNotIn('name-', text)
            self.assertNotIn(TOKEN, text)


class ReleaseStoreCommand(unittest.TestCase):
    def make(self, stdout):
        calls = []

        def runner(argv, **kw):
            calls.append((argv, kw))
            return type('R', (), {'returncode': 0, 'stdout': stdout, 'stderr': ''})()

        cfg = dt.Config(token='x', guild_id=GUILD, discord_role_id=ROLE, ptr_realm_id=PTR, owner_account_id=OWNER,
                        role_name='PTR Tester', instance='production', release_cmd='sudo -n bezgelor-release',
                        max_changes=25)
        return dt.ReleaseStore(cfg, run=runner), calls

    def test_snapshot_runs_one_eval_without_a_shell(self):
        snap = {'role': None, 'linked': [], 'holders': [], 'staff_ids': [], 'realm_id': 1, 'label': 'production',
                'owner_exists': True}
        store, calls = self.make('some log line\n' + dt.MARK + json.dumps(snap) + '\n')
        self.assertEqual(store.snapshot(), snap)
        argv, kw = calls[0]
        self.assertEqual(argv[:5], ['sudo', '-n', 'bezgelor-release', '--instance', 'production'])
        self.assertEqual(argv[5], 'eval')
        self.assertEqual(len(argv), 7)
        self.assertNotIn('remote', argv)
        self.assertFalse(kw.get('shell'))
        self.assertIn('"PTR Tester"', argv[6])

    def test_apply_uses_the_admin_page_functions(self):
        store, calls = self.make(dt.MARK + json.dumps({'granted': [10], 'revoked': [11]}) + '\n')
        self.assertEqual(store.apply([10], [11]), {'granted': [10], 'revoked': [11]})
        code = calls[0][0][6]
        for needle in ('Authorization.assign_role(', 'Authorization.remove_role(', 'Authorization.log_action(',
                       '"user.assign_role"', '"user.remove_role"', 'realm_id: 2', 'is_nil(ar.assigned_by)'):
            self.assertIn(needle, code)

    def test_linked_snapshot_reads_live_unbanned_accounts_with_the_badge_shown(self):
        snap = {'linked': [{'id': 10, 'discord_id': '501'}], 'unqualified': []}
        store, calls = self.make(dt.MARK + json.dumps(snap) + '\n')
        self.assertEqual(store.linked_snapshot(), snap)
        argv, kw = calls[0]
        self.assertEqual(argv[5], 'eval')
        self.assertFalse(kw.get('shell'))
        code = argv[6]
        for needle in ('not is_nil(a.discord_id)', 'is_nil(a.deleted_at)', 'a.discord_badge_hidden == false',
                       'AccountSuspension', 'is_nil(s.end_time)'):
            self.assertIn(needle, code)

    def test_missing_result_line_is_an_error(self):
        store, _ = self.make('boom\n')
        with self.assertRaises(dt.StoreError):
            store.snapshot()

    def test_role_name_cannot_inject_code(self):
        with self.assertRaises(dt.ConfigError):
            dt.check_role_name('x#{System.cmd("id", [])}')


if __name__ == '__main__':
    unittest.main()
