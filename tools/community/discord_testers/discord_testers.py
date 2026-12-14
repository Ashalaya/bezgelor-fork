#!/usr/bin/env python3
"""Make the holders of a Discord role testers on the PTR, and only them. README.md in this folder is the runbook.

    python3 discord_testers.py                      # dry run: print what would change
    python3 discord_testers.py --apply              # make the changes
    python3 discord_testers.py --apply --verbose    # also print the Discord ids of members with no linked account

Discord side: the members of one guild holding one role, read with a bot token over the REST API
(GET /guilds/{guild}/members, paged; needs the Server Members intent; read-only, no gateway).

Bezgelor side: an account is matched by the Discord account linked on the portal (`accounts.discord_id`). A
matched account gets one dedicated role (BEZGELOR_TESTER_ROLE, default "PTR Tester") assigned for the PTR realm
only (`account_roles.realm_id` = BEZGELOR_PTR_REALM_ID), so it never counts on production. The sync's own
assignments are those with no assigner (`assigned_by` nil) and that realm: it never removes any other, never
touches any other role, and never revokes from the owner's account or from staff. Changes go through
`bezgelor-release --instance <instance> eval` with the functions the portal's user page uses
(`BezgelorDb.Authorization.assign_role/4`, `remove_role/2`, `log_action/6`), so each one is in the audit log
under the owner's account.

Refuses (exit 1, nothing changed) when more than --max-changes accounts would change (default 25; --force-large
overrides), when Discord shows nobody with the role while accounts hold the sync's assignment (an outage or a
permission error looks like that), when the role is missing or holds a staff permission, or when the PTR realm is
the instance's own realm. Exit 2 on a configuration, Discord or eval error. Standard library only.
"""
import argparse
import json
import os
import re
import shlex
import stat
import subprocess
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field

API = 'https://discord.com/api/v10'
PAGE = 1000
MAX_RETRIES = 5
USER_AGENT = 'DiscordBot (https://github.com/jrimmer/bezgelor, 1.0) bezgelor-discord-testers'
DEFAULT_ENV = os.path.expanduser('~/.config/bezgelor/discord-testers.env')
DEFAULT_ROLE = 'PTR Tester'
MARK = 'DISCORD_TESTERS_JSON '


class ConfigError(Exception):
    pass


class DiscordError(Exception):
    pass


class StoreError(Exception):
    pass


# -- configuration ---------------------------------------------------------------------------------------------

@dataclass
class Config:
    token: str = field(repr=False)
    guild_id: str
    discord_role_id: str
    ptr_realm_id: int
    owner_account_id: int
    role_name: str = DEFAULT_ROLE
    instance: str = 'production'
    release_cmd: str = 'bezgelor-release'
    max_changes: int = 25


def check_role_name(name):
    """The role name goes into Elixir source as a string literal: letters, digits, spaces and ._- only."""
    if not re.fullmatch(r'[A-Za-z0-9 ._-]{1,100}', name or ''):
        raise ConfigError('BEZGELOR_TESTER_ROLE may hold only letters, digits, spaces and ._-')
    return name


def _snowflake(name, value):
    if not re.fullmatch(r'\d{1,20}', value or ''):
        raise ConfigError(f'{name} must be a Discord id (digits)')
    return value


def _int(name, value):
    if not re.fullmatch(r'\d{1,9}', value or ''):
        raise ConfigError(f'{name} must be a whole number')
    return int(value)


def read_env_file(path):
    try:
        st = os.stat(path)
    except OSError:
        raise ConfigError(f'no env file at {path} (README.md, "Token and ids")')
    if st.st_mode & (stat.S_IRWXG | stat.S_IRWXO):
        raise ConfigError(f'{path} is readable by others; chmod 600 it')
    values = {}
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#') or '=' not in line:
                continue
            k, v = line.split('=', 1)
            values[k.strip()] = v.strip().strip('"').strip("'")
    return values


def load_config(path):
    v = read_env_file(path)
    if not v.get('DISCORD_BOT_TOKEN'):
        raise ConfigError('DISCORD_BOT_TOKEN is not set in the env file')
    instance = v.get('BEZGELOR_INSTANCE', 'production')
    if not re.fullmatch(r'[a-z0-9_-]{1,32}', instance):
        raise ConfigError('BEZGELOR_INSTANCE must be an instance name')
    return Config(
        token=v['DISCORD_BOT_TOKEN'],
        guild_id=_snowflake('DISCORD_GUILD_ID', v.get('DISCORD_GUILD_ID')),
        discord_role_id=_snowflake('DISCORD_TESTER_ROLE_ID', v.get('DISCORD_TESTER_ROLE_ID')),
        ptr_realm_id=_int('BEZGELOR_PTR_REALM_ID', v.get('BEZGELOR_PTR_REALM_ID')),
        owner_account_id=_int('BEZGELOR_OWNER_ACCOUNT_ID', v.get('BEZGELOR_OWNER_ACCOUNT_ID')),
        role_name=check_role_name(v.get('BEZGELOR_TESTER_ROLE', DEFAULT_ROLE)),
        instance=instance,
        release_cmd=v.get('BEZGELOR_RELEASE_CMD', 'bezgelor-release'),
        max_changes=_int('MAX_CHANGES', v.get('MAX_CHANGES', '25')),
    )


# -- Discord ---------------------------------------------------------------------------------------------------

def urllib_http(method, url, headers):
    """(status, headers, body) for one request; HTTP errors are returned, not raised. Never logs headers."""
    req = urllib.request.Request(url, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, dict(resp.headers), resp.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers or {}), e.read() or b''
    except (urllib.error.URLError, OSError) as e:
        raise DiscordError(f'cannot reach Discord: {getattr(e, "reason", e)}') from None


class DiscordClient:
    def __init__(self, token, http=urllib_http, sleep=time.sleep):
        self._headers = {'Authorization': 'Bot ' + token, 'User-Agent': USER_AGENT}
        self._http = http
        self._sleep = sleep

    def _get(self, url):
        for _ in range(MAX_RETRIES + 1):
            status, headers, body = self._http('GET', url, self._headers)
            if status == 429:
                self._sleep(_retry_after(headers, body))
                continue
            if status != 200:
                raise DiscordError(f'Discord answered {status} for the member list ({_message(body)}); '
                                   'check the bot token, that the bot is in the guild and that the Server '
                                   'Members intent is on')
            if str(headers.get('X-RateLimit-Remaining', '1')) == '0':
                self._sleep(float(headers.get('X-RateLimit-Reset-After', '1')))
            return json.loads(body)
        raise DiscordError(f'Discord kept rate limiting after {MAX_RETRIES} retries')

    def members_with_role(self, guild_id, role_id):
        """The user ids of the guild's members holding role_id, over every page."""
        ids, after = set(), 0
        while True:
            page = self._get(f'{API}/guilds/{guild_id}/members?limit={PAGE}&after={after}')
            for m in page:
                if role_id in (m.get('roles') or []):
                    ids.add(str(m['user']['id']))
            if len(page) < PAGE:
                return ids
            after = max(int(m['user']['id']) for m in page)


def _retry_after(headers, body):
    try:
        return float(json.loads(body).get('retry_after'))
    except (ValueError, TypeError, AttributeError):
        return float(headers.get('Retry-After', '5'))


def _message(body):
    try:
        return str(json.loads(body).get('message', ''))[:120]
    except (ValueError, AttributeError):
        return ''


# -- Bezgelor --------------------------------------------------------------------------------------------------

_PRELUDE = ('Application.load(:bezgelor_db); Enum.each([:bezgelor_core, :bezgelor_realm, :bezgelor_world], '
            '&Application.load/1); import Ecto.Query; alias BezgelorDb.{Repo, Authorization}; '
            'alias BezgelorDb.Authorization.Registry; '
            'alias BezgelorDb.Schema.{Account, AccountRole, Role, RolePermission, Permission}; ')

_ROLE_KEYS = ('keys = if role, do: Repo.all(from p in Permission, join: rp in RolePermission, '
              'on: rp.permission_id == p.id, where: rp.role_id == ^role.id, select: p.key), else: []; '
              'staff = Registry.staff_keys(); ')

_SNAPSHOT = (
    'role = Repo.get_by(Role, name: {role}); ' + _ROLE_KEYS +
    'linked = Repo.all(from a in Account, where: not is_nil(a.discord_id) and is_nil(a.deleted_at), '
    'select: %{{id: a.id, discord_id: a.discord_id}}); '
    'holders = if role, do: Repo.all(from ar in AccountRole, where: ar.role_id == ^role.id, '
    'select: %{{account_id: ar.account_id, realm_id: ar.realm_id, assigned_by: ar.assigned_by}}), else: []; '
    'staff_ids = Repo.all(from ar in AccountRole, join: rp in RolePermission, on: rp.role_id == ar.role_id, '
    'join: p in Permission, on: p.id == rp.permission_id, where: p.key in ^staff, distinct: true, '
    'select: ar.account_id); '
    '%{{role: role && %{{id: role.id, name: role.name, protected: role.protected, '
    'staff_keys: Enum.filter(keys, &(&1 in staff))}}, linked: linked, holders: holders, staff_ids: staff_ids, '
    'realm_id: BezgelorCore.Realm.id(), label: BezgelorCore.Realm.label(), '
    'owner_exists: Repo.get(Account, {owner}) != nil}}'
)

# One transaction. A grant is skipped when the account already holds the role in any form; a revoke happens only
# while the row is still the sync's own (no assigner, the PTR realm) and never for the owner's account.
_APPLY = (
    'Repo.transaction(fn -> role = Repo.get_by!(Role, name: {role}); ' + _ROLE_KEYS +
    'if Enum.any?(keys, &(&1 in staff)), do: Repo.rollback(:role_has_staff_permissions); '
    'owner = Repo.get!(Account, {owner}); '
    'info = %{{role_name: role.name, realm_id: {realm}, via: "discord_tester_sync"}}; '
    'granted = Enum.flat_map({grants}, fn id -> '
    'held = Repo.exists?(from ar in AccountRole, where: ar.account_id == ^id and ar.role_id == ^role.id); '
    'case {{held, Repo.get(Account, id)}} do {{false, %Account{{}} = a}} -> '
    '{{:ok, _}} = Authorization.assign_role(a, role, nil, realm_id: {realm}); '
    '{{:ok, _}} = Authorization.log_action(owner, "user.assign_role", "account", id, info); [id]; '
    '_ -> [] end end); '
    'revoked = Enum.flat_map({revokes}, fn id -> '
    'ours = Repo.all(from ar in AccountRole, where: ar.account_id == ^id and ar.role_id == ^role.id and '
    'is_nil(ar.assigned_by) and ar.realm_id == ^{realm}, lock: "FOR UPDATE", select: ar.account_id); '
    'if ours == [] or id == owner.id, do: [], else: ('
    '{{:ok, _}} = Authorization.remove_role(%Account{{id: id}}, role); '
    '{{:ok, _}} = Authorization.log_action(owner, "user.remove_role", "account", id, info); [id]) end); '
    '%{{granted: granted, revoked: revoked}} end)'
)


def _wrap(body):
    return (_PRELUDE + '{:ok, out, _} = Ecto.Migrator.with_repo(Repo, fn _ -> ' + body + ' end); '
            'out = case out do {:ok, m} -> m; {:error, e} -> %{error: inspect(e)}; m -> m end; '
            f'IO.puts({json.dumps(MARK)} <> Jason.encode!(out))')


def _ids(ids):
    return '[' + ', '.join(str(int(i)) for i in ids) + ']'


class ReleaseStore:
    """The production database, through `bezgelor-release --instance <i> eval` (never `remote`)."""

    def __init__(self, cfg, run=subprocess.run):
        self.cfg = cfg
        self._run = run

    def _eval(self, code):
        argv = shlex.split(self.cfg.release_cmd) + ['--instance', self.cfg.instance, 'eval', code]
        r = self._run(argv, capture_output=True, text=True, timeout=300, stdin=subprocess.DEVNULL)
        for line in (r.stdout or '').splitlines():
            if line.startswith(MARK):
                out = json.loads(line[len(MARK):])
                if isinstance(out, dict) and 'error' in out:
                    raise StoreError(f'eval refused: {out["error"]}')
                return out
        tail = ((r.stderr or '') + (r.stdout or '')).strip().splitlines()[-5:]
        raise StoreError(f'eval exited {r.returncode} without a result: ' + ' | '.join(tail))

    def snapshot(self):
        role = json.dumps(check_role_name(self.cfg.role_name))
        return self._eval(_wrap(_SNAPSHOT.format(role=role, owner=int(self.cfg.owner_account_id))))

    def apply(self, grants, revokes):
        role = json.dumps(check_role_name(self.cfg.role_name))
        return self._eval(_wrap(_APPLY.format(role=role, owner=int(self.cfg.owner_account_id),
                                              realm=int(self.cfg.ptr_realm_id), grants=_ids(grants),
                                              revokes=_ids(revokes))))


# -- the plan --------------------------------------------------------------------------------------------------

@dataclass
class Plan:
    grants: list
    revokes: list
    kept_protected: list
    by_hand: int
    linked_members: int
    unlinked: list
    ours: int


def make_plan(snap, member_ids, cfg):
    linked = {}
    for a in snap['linked']:
        linked.setdefault(str(a['discord_id']), []).append(int(a['id']))
    desired = {acc for d in member_ids for acc in linked.get(d, [])}
    holders = {int(h['account_id']) for h in snap['holders']}
    ours = {int(h['account_id']) for h in snap['holders']
            if h['assigned_by'] is None and h['realm_id'] == cfg.ptr_realm_id}
    protected = set(map(int, snap['staff_ids'])) | {cfg.owner_account_id}
    leaving = ours - desired
    return Plan(
        grants=sorted(desired - holders),
        revokes=sorted(leaving - protected),
        kept_protected=sorted(leaving & protected),
        by_hand=len(holders - ours),
        linked_members=sum(1 for d in member_ids if d in linked),
        unlinked=sorted(d for d in member_ids if d not in linked),
        ours=len(ours),
    )


def refusals(snap, plan, member_ids, cfg, force_large):
    out = []
    role = snap.get('role')
    if not role:
        out.append(f'the role "{cfg.role_name}" does not exist on {cfg.instance}; create it first (README.md)')
    elif role.get('staff_keys'):
        out.append(f'the role "{cfg.role_name}" holds staff permissions ({", ".join(role["staff_keys"])}); '
                   'this sync manages only a role without them')
    if snap.get('realm_id') == cfg.ptr_realm_id:
        out.append(f'BEZGELOR_PTR_REALM_ID {cfg.ptr_realm_id} is the realm of {cfg.instance} itself; '
                   'the role would count there')
    if not snap.get('owner_exists', False):
        out.append(f'BEZGELOR_OWNER_ACCOUNT_ID {cfg.owner_account_id} is not an account on {cfg.instance}')
    if not member_ids and plan.ours:
        out.append(f'Discord returned zero members with the role while {plan.ours} accounts hold it from this '
                   'sync: likely an outage or a permission problem, so nothing is revoked (remove them by hand '
                   'on the portal if the role really is empty)')
    n = len(plan.grants) + len(plan.revokes)
    if n > cfg.max_changes and not force_large:
        out.append(f'{n} accounts would change, more than the limit of {cfg.max_changes}; '
                   'rerun with --force-large if that is right')
    return out


def report(plan, member_ids, verbose, out):
    print(f'Discord: {len(member_ids)} members hold the role; {plan.linked_members} linked to an account, '
          f'{len(plan.unlinked)} not linked.', file=out)
    if verbose:
        for d in plan.unlinked:
            print(f'  not linked: discord id {d}', file=out)
    for a in plan.grants:
        print(f'+ grant  account {a}', file=out)
    for a in plan.revokes:
        print(f'- revoke account {a}', file=out)
    if plan.kept_protected or plan.by_hand:
        print(f'= {len(plan.kept_protected)} kept (owner or staff), {plan.by_hand} held by hand (left alone)',
              file=out)


# -- main ------------------------------------------------------------------------------------------------------

def main(argv=None, http=urllib_http, store_factory=ReleaseStore, sleep=time.sleep):
    p = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    p.add_argument('--env-file', default=DEFAULT_ENV, help=f'token and ids (default {DEFAULT_ENV}, mode 600)')
    p.add_argument('--apply', action='store_true', help='make the changes (default: dry run)')
    p.add_argument('--force-large', action='store_true', help='allow more than --max-changes changes')
    p.add_argument('--max-changes', type=int, help='refuse above this many changes (default MAX_CHANGES or 25)')
    p.add_argument('--verbose', action='store_true', help='print the Discord ids of members with no linked account')
    args = p.parse_args(argv)

    try:
        cfg = load_config(args.env_file)
        if args.max_changes is not None:
            cfg.max_changes = args.max_changes
        member_ids = DiscordClient(cfg.token, http=http, sleep=sleep).members_with_role(
            cfg.guild_id, cfg.discord_role_id)
        store = store_factory(cfg)
        snap = store.snapshot()
    except (ConfigError, DiscordError, StoreError) as e:
        print(f'error: {e}', file=sys.stderr)
        return 2

    plan = make_plan(snap, member_ids, cfg)
    report(plan, member_ids, args.verbose, sys.stdout)

    refused = refusals(snap, plan, member_ids, cfg, args.force_large)
    if refused:
        for r in refused:
            print(f'refused: {r}', file=sys.stderr)
        return 1
    if not plan.grants and not plan.revokes:
        print('No changes.')
        return 0
    if not args.apply:
        print(f'Dry run: {len(plan.grants)} to grant, {len(plan.revokes)} to revoke. '
              'Run with --apply to make these changes.')
        return 0
    try:
        done = store.apply(plan.grants, plan.revokes)
    except StoreError as e:
        print(f'error: {e}', file=sys.stderr)
        return 2
    print(f'Applied: {len(done["granted"])} granted, {len(done["revoked"])} revoked.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
