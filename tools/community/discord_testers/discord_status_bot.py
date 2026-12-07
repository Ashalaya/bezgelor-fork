#!/usr/bin/env python3
"""Answer /status, /players and /records in the Bezgelor Discord. README.md in this folder ("Status bot") is the
runbook.

    python3 discord_status_bot.py --register    # once: create the three slash commands in the guild
    python3 discord_status_bot.py --check       # print the answers (health API, and /records when configured)
    python3 discord_status_bot.py               # run: connect to the gateway and answer (the systemd service)

It reads the server's loopback health API (`GET <BEZGELOR_HEALTH_URL>/health`, and the PTR's when
BEZGELOR_PTR_HEALTH_URL is set) and answers with the status, build, uptime, the three listeners and the number of
players in the world. Counts only: no name, account, position or anything else about a player is ever read into a
reply. Nothing listens: the bot keeps one outbound websocket to Discord's gateway (intents 0, no privileged intent)
and answers each command with the interaction callback over REST. /records reads daily counts from the production
database with `psql` over the local socket as the read-only role named like the bot's OS user (peer authentication;
two constant queries, see "/records" below): counts and dates only.

Safety: answers only application commands named status, players or records, from its own application, in the configured
guild (DMs and other guilds are ignored), and only to members holding a role in DISCORD_ALLOWED_ROLE_IDS, users in
DISCORD_ADMIN_USER_IDS or the guild owner, checked here on every command (nobody when both lists are empty; anyone
else gets an ephemeral "You do not have access to this command."); per-user and global rate limits; never echoes user input (replies are
built from fixed text, whitelisted words and numbers, with mentions disabled); no write command exists; the token
comes from an env file that must be mode 600, and is never printed or logged; logs carry counts only.

Standard library only: the websocket client (RFC 6455: handshake, masking, ping/pong, close, fragmentation) is
`WebSocket` below. Exit 2 on a configuration error or a gateway close that retrying cannot fix (bad token,
disallowed intents), so systemd does not restart it in a loop.
"""
import argparse
import base64
import collections
import datetime
import hashlib
import ipaddress
import json
import logging
import os
import platform
import queue
import random
import re
import signal
import socket
import ssl
import stat
import struct
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

API = 'https://discord.com/api/v10'
GATEWAY_QUERY = '?v=10&encoding=json'
USER_AGENT = 'DiscordBot (https://github.com/jrimmer/bezgelor, 1.0) bezgelor-discord-status-bot'
ENV_NAME = 'discord-status-bot.env'
DEFAULT_ENV = os.path.expanduser('~/.config/bezgelor/' + ENV_NAME)
DEFAULT_HEALTH = 'http://127.0.0.1:4002'
CACHE_SECONDS = 10.0
HEALTH_TIMEOUT = 2.0
MAX_HEALTH_BYTES = 1 << 20
MAX_MESSAGE = 8 << 20
COMMANDS = {
    'status': 'Is the Bezgelor server up? Status, build, uptime and listeners.',
    'players': 'How many players are online (and on the PTR).',
    'records': 'Daily numbers day over day and week over week, best days and all-time totals.',
}
# What a command costs against the per-user rate limit (/records runs database queries).
COMMAND_COST = {'records': 2}
# Close codes after which retrying cannot help (bad token, sharding, API version, intents).
FATAL_CLOSES = {4004, 4010, 4011, 4012, 4013, 4014}
# Close codes after which the session cannot be resumed.
FRESH_CLOSES = {4003, 4007, 4009}
SNOWFLAKE = re.compile(r'\d{1,20}')
ITOKEN = re.compile(r'[A-Za-z0-9._-]{1,500}')

LOG = logging.getLogger('discord_status_bot')


class ConfigError(Exception):
    pass


class GatewayError(Exception):
    pass


class FatalGateway(GatewayError):
    def __init__(self, code):
        super().__init__(f'the gateway closed with {code}, which retrying cannot fix')
        self.code = code


class WsError(Exception):
    pass


class WsProtocolError(WsError):
    pass


class WsTimeout(WsError):
    pass


class WsClosed(WsError):
    def __init__(self, code=1006, reason=''):
        super().__init__(f'websocket closed ({code})')
        self.code = code
        self.reason = reason


class TokenFilter(logging.Filter):
    """Defence in depth: a log record that somehow holds a secret has it replaced."""

    def __init__(self, secrets):
        super().__init__()
        self.secrets = [s for s in secrets if s]

    def filter(self, record):
        msg = record.getMessage()
        if any(s in msg for s in self.secrets):
            for s in self.secrets:
                msg = msg.replace(s, '[redacted]')
            record.msg, record.args = msg, ()
        return True


# -- configuration ---------------------------------------------------------------------------------------------

@dataclass
class Config:
    token: str = field(repr=False)
    guild_id: str
    health_url: str = DEFAULT_HEALTH
    ptr_health_url: str = None
    user_limit: tuple = (3, 60)        # attempts per user per window (seconds), denied ones included
    global_limit: tuple = (30, 60)     # attempts in all per window
    allowed_role_ids: frozenset = frozenset()   # members holding one of these Discord roles are answered
    admin_user_ids: frozenset = frozenset()     # and these Discord users (the guild owner too, when either is set)
    records_socket_dir: str = '/var/run/postgresql'     # /records: psql over this local socket directory,
    records_database: str = 'bezgelor_production'        # to this database,
    records_role: str = 'bezgelor-discord'               # as this role: the bot's own OS user (peer authentication)
    records_psql: str = 'psql'


def _url(name, value):
    value = (value or '').strip().rstrip('/')
    p = urllib.parse.urlparse(value)
    if p.scheme not in ('http', 'https') or not p.hostname or p.query or p.fragment or p.username:
        raise ConfigError(f'{name} must be an http(s) base URL such as {DEFAULT_HEALTH}')
    return value


def _limit(name, value, default):
    if value is None:
        return default
    m = re.fullmatch(r'(\d{1,4})/(\d{1,5})', value.strip())
    if not m or int(m.group(1)) < 1 or int(m.group(2)) < 1:
        raise ConfigError(f'{name} must be COUNT/SECONDS, for example 3/60')
    return int(m.group(1)), int(m.group(2))


def _ids(name, value):
    ids = [p.strip() for p in (value or '').split(',') if p.strip()]
    for i in ids:
        if not SNOWFLAKE.fullmatch(i):
            raise ConfigError(f'{name} must be a comma-separated list of Discord ids (digits)')
    return frozenset(ids)


PG_NAME = re.compile(r'[A-Za-z_][A-Za-z0-9_-]{0,62}')
SOCKET_DIR = re.compile(r'/[A-Za-z0-9._/-]{1,200}')
PSQL_PATH = re.compile(r'psql|/[A-Za-z0-9._/-]{1,200}')


def _records_setting(name, value, default, pattern):
    """A /records connection setting: a socket directory, a database or role name, or the psql path. Each is checked
    so nothing in it can be read by psql as an option."""
    value = (value or '').strip() or default
    if not pattern.fullmatch(value):
        raise ConfigError(f'{name} is not valid (README.md, "/records")')
    return value


def read_env_file(path):
    try:
        st = os.stat(path)
    except OSError:
        raise ConfigError(f'no env file at {path} (README.md, "Status bot")')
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
    guild = v.get('DISCORD_GUILD_ID', '')
    if not SNOWFLAKE.fullmatch(guild):
        raise ConfigError('DISCORD_GUILD_ID must be a Discord id (digits)')
    ptr = v.get('BEZGELOR_PTR_HEALTH_URL')
    return Config(
        token=v['DISCORD_BOT_TOKEN'],
        guild_id=guild,
        health_url=_url('BEZGELOR_HEALTH_URL', v.get('BEZGELOR_HEALTH_URL') or DEFAULT_HEALTH),
        ptr_health_url=_url('BEZGELOR_PTR_HEALTH_URL', ptr) if ptr else None,
        user_limit=_limit('RATE_PER_USER', v.get('RATE_PER_USER'), (3, 60)),
        global_limit=_limit('RATE_GLOBAL', v.get('RATE_GLOBAL'), (30, 60)),
        allowed_role_ids=_ids('DISCORD_ALLOWED_ROLE_IDS', v.get('DISCORD_ALLOWED_ROLE_IDS')),
        admin_user_ids=_ids('DISCORD_ADMIN_USER_IDS', v.get('DISCORD_ADMIN_USER_IDS')),
        records_socket_dir=_records_setting('BEZGELOR_RECORDS_SOCKET_DIR', v.get('BEZGELOR_RECORDS_SOCKET_DIR'),
                                            '/var/run/postgresql', SOCKET_DIR),
        records_database=_records_setting('BEZGELOR_RECORDS_DATABASE', v.get('BEZGELOR_RECORDS_DATABASE'),
                                          'bezgelor_production', PG_NAME),
        records_role=_records_setting('BEZGELOR_RECORDS_ROLE', v.get('BEZGELOR_RECORDS_ROLE'), 'bezgelor-discord',
                                      PG_NAME),
        records_psql=_records_setting('BEZGELOR_RECORDS_PSQL', v.get('BEZGELOR_RECORDS_PSQL'), 'psql', PSQL_PATH),
    )


def log_access(cfg):
    """Say at startup who can be answered, as counts. With no list configured nobody is (fail closed)."""
    if not cfg.allowed_role_ids and not cfg.admin_user_ids:
        LOG.warning('neither DISCORD_ALLOWED_ROLE_IDS nor DISCORD_ADMIN_USER_IDS is set: the bot answers nobody '
                    '(every command gets "%s")', DENIED)
    else:
        LOG.info('answering the holders of %d role(s), %d admin user(s) and the guild owner',
                 len(cfg.allowed_role_ids), len(cfg.admin_user_ids))


def default_env_file():
    """systemd's LoadCredential= puts the env file in $CREDENTIALS_DIRECTORY; otherwise ~/.config/bezgelor."""
    creds = os.environ.get('CREDENTIALS_DIRECTORY')
    if creds and os.path.exists(os.path.join(creds, ENV_NAME)):
        return os.path.join(creds, ENV_NAME)
    return DEFAULT_ENV


# -- HTTP ------------------------------------------------------------------------------------------------------

_NO_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def urllib_http(method, url, headers, body=None, timeout=10):
    """(status, headers, body) for one request; HTTP errors are returned, not raised. Never logs headers or URLs
    (interaction URLs hold the interaction's token)."""
    req = urllib.request.Request(url, method=method, headers=headers, data=body)
    opener = _NO_PROXY if urllib.parse.urlparse(url).hostname in ('127.0.0.1', 'localhost', '::1') else None
    try:
        with (opener.open(req, timeout=timeout) if opener else urllib.request.urlopen(req, timeout=timeout)) as r:
            return r.status, dict(r.headers), r.read(MAX_HEALTH_BYTES + 1)
    except urllib.error.HTTPError as e:
        with e:
            return e.code, dict(e.headers or {}), e.read(MAX_HEALTH_BYTES + 1) or b''


def rest_call(http, method, url, token=None, payload=None, timeout=10):
    """One Discord REST call with one wait on a 429. Returns (status, parsed JSON or None)."""
    headers = {'User-Agent': USER_AGENT}
    if token:
        headers['Authorization'] = f'Bot {token}'
    body = None
    if payload is not None:
        headers['Content-Type'] = 'application/json'
        body = json.dumps(payload).encode()
    for attempt in range(2):
        status, rh, data = http(method, url, headers, body, timeout)
        if status == 429 and attempt == 0:
            try:
                wait = float(json.loads(data).get('retry_after', 1))
            except (ValueError, AttributeError):
                wait = 1.0
            time.sleep(min(max(wait, 0.1), 5.0))
            continue
        break
    try:
        parsed = json.loads(data) if data else None
    except ValueError:
        parsed = None
    return status, parsed


# -- the websocket client (RFC 6455) ---------------------------------------------------------------------------

WS_GUID = b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
OP_CONT, OP_TEXT, OP_BINARY, OP_CLOSE, OP_PING, OP_PONG = 0, 1, 2, 8, 9, 10


def _xor(data, key):
    n = len(data)
    if not n:
        return b''
    k = (key * (n // 4 + 1))[:n]
    return (int.from_bytes(data, 'big') ^ int.from_bytes(k, 'big')).to_bytes(n, 'big')


def _is_loopback(host):
    if host == 'localhost':
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


class WebSocket:
    """A client websocket over one socket: text messages in and out, control frames handled inside `recv`.
    No extensions are negotiated (no compression). Not thread safe; one thread owns it."""

    def __init__(self, sock, leftover=b''):
        self.sock = sock
        self.buf = bytearray(leftover)
        self.close_sent = False
        self._frag_op = None
        self._frag = bytearray()

    @classmethod
    def connect(cls, url, allow_insecure_loopback=False, timeout=15):
        p = urllib.parse.urlparse(url)
        if p.scheme == 'ws':
            if not (allow_insecure_loopback and _is_loopback(p.hostname or '')):
                raise WsProtocolError('plain ws:// is allowed only to the loopback address, for tests')
        elif p.scheme != 'wss':
            raise WsProtocolError('not a websocket URL')
        host, port = p.hostname, p.port or (443 if p.scheme == 'wss' else 80)
        path = (p.path or '/') + (f'?{p.query}' if p.query else '')
        raw = socket.create_connection((host, port), timeout=timeout)
        try:
            sock = raw
            if p.scheme == 'wss':
                sock = ssl.create_default_context().wrap_socket(raw, server_hostname=host)
            key = base64.b64encode(os.urandom(16))
            netloc = host if p.port is None else f'{host}:{p.port}'
            request = (f'GET {path} HTTP/1.1\r\nHost: {netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
                       f'Sec-WebSocket-Key: {key.decode()}\r\nSec-WebSocket-Version: 13\r\n'
                       f'User-Agent: {USER_AGENT}\r\n\r\n')
            sock.sendall(request.encode())
            head = b''
            while b'\r\n\r\n' not in head:
                data = sock.recv(4096)
                if not data:
                    raise WsProtocolError('the server closed during the handshake')
                head += data
                if len(head) > 16384:
                    raise WsProtocolError('handshake response too large')
            head, leftover = head.split(b'\r\n\r\n', 1)
            lines = head.decode('latin-1').split('\r\n')
            parts = lines[0].split(' ', 2)
            if len(parts) < 2 or parts[1] != '101':
                raise WsProtocolError(f'handshake refused: {lines[0][:60]}')
            headers = {}
            for line in lines[1:]:
                if ':' in line:
                    k, v = line.split(':', 1)
                    headers[k.strip().lower()] = v.strip()
            expected = base64.b64encode(hashlib.sha1(key + WS_GUID).digest()).decode()
            if (headers.get('upgrade', '').lower() != 'websocket'
                    or 'upgrade' not in headers.get('connection', '').lower()
                    or headers.get('sec-websocket-accept') != expected
                    or 'sec-websocket-extensions' in headers):
                raise WsProtocolError('bad handshake response')
            return cls(sock, leftover)
        except BaseException:
            raw.close()
            raise

    # sending

    def _send(self, op, payload, fin=True):
        n = len(payload)
        head = bytes([(0x80 if fin else 0) | op])
        if n < 126:
            head += bytes([0x80 | n])
        elif n < 65536:
            head += bytes([0x80 | 126]) + struct.pack('>H', n)
        else:
            head += bytes([0x80 | 127]) + struct.pack('>Q', n)
        mask = os.urandom(4)
        self.sock.sendall(head + mask + _xor(payload, mask))

    def send_text(self, text):
        self._send(OP_TEXT, text.encode())

    def close(self, code=1000, reason=''):
        """Send a close frame (once), wait briefly for the server's, then close the socket."""
        try:
            if not self.close_sent:
                self.close_sent = True
                self._send(OP_CLOSE, struct.pack('>H', code) + reason.encode()[:120])
                end = time.monotonic() + 1.0
                while time.monotonic() < end:
                    self.recv(max(end - time.monotonic(), 0.01))
        except (WsError, OSError):
            pass
        finally:
            try:
                self.sock.close()
            except OSError:
                pass

    # receiving

    def _frame(self):
        """One complete frame from the buffer as (fin, opcode, payload), or None when it is not all here."""
        b = self.buf
        if len(b) < 2:
            return None
        fin, rsv, op = b[0] & 0x80, b[0] & 0x70, b[0] & 0x0F
        masked, n, i = b[1] & 0x80, b[1] & 0x7F, 2
        if rsv:
            raise WsProtocolError('reserved bits set without an extension')
        if masked:
            raise WsProtocolError('a frame from the server was masked')
        if n == 126:
            if len(b) < 4:
                return None
            n, i = struct.unpack('>H', b[2:4])[0], 4
        elif n == 127:
            if len(b) < 10:
                return None
            n, i = struct.unpack('>Q', b[2:10])[0], 10
        if op >= 8 and (n > 125 or not fin):
            raise WsProtocolError('bad control frame')
        if n > MAX_MESSAGE:
            raise WsProtocolError('frame too large')
        if len(b) < i + n:
            return None
        payload = bytes(b[i:i + n])
        del b[:i + n]
        return bool(fin), op, payload

    def recv(self, timeout):
        """The next whole text message (str) or binary message (bytes). Answers pings, raises WsClosed on a close
        frame or a lost connection, WsTimeout when nothing whole arrived in `timeout` seconds (a partial frame
        stays buffered)."""
        deadline = time.monotonic() + timeout
        while True:
            frame = self._frame()
            if frame is None:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise WsTimeout('no message')
                self.sock.settimeout(remaining)
                try:
                    data = self.sock.recv(65536)
                except (socket.timeout, TimeoutError):
                    raise WsTimeout('no message')
                except OSError as e:
                    raise WsClosed(1006, f'connection lost: {type(e).__name__}')
                if not data:
                    raise WsClosed(1006, 'connection lost')
                self.buf += data
                continue
            fin, op, payload = frame
            if op == OP_PING:
                self._send(OP_PONG, payload)
            elif op == OP_PONG:
                pass
            elif op == OP_CLOSE:
                code = struct.unpack('>H', payload[:2])[0] if len(payload) >= 2 else 1005
                if not self.close_sent:
                    self.close_sent = True
                    try:
                        self._send(OP_CLOSE, payload[:2])
                    except OSError:
                        pass
                raise WsClosed(code, payload[2:].decode('utf-8', 'replace'))
            elif op in (OP_TEXT, OP_BINARY):
                if self._frag_op is not None:
                    raise WsProtocolError('a new message began inside a fragmented one')
                if fin:
                    return payload.decode('utf-8') if op == OP_TEXT else payload
                self._frag_op, self._frag = op, bytearray(payload)
            elif op == OP_CONT:
                if self._frag_op is None:
                    raise WsProtocolError('a continuation frame with no message')
                self._frag += payload
                if len(self._frag) > MAX_MESSAGE:
                    raise WsProtocolError('message too large')
                if fin:
                    data, op0 = bytes(self._frag), self._frag_op
                    self._frag_op, self._frag = None, bytearray()
                    return data.decode('utf-8') if op0 == OP_TEXT else data
            else:
                raise WsProtocolError(f'unknown opcode {op}')


# -- the gateway -----------------------------------------------------------------------------------------------

def _gateway_host_ok(url, allow_insecure_loopback):
    p = urllib.parse.urlparse(url)
    host = p.hostname or ''
    if p.scheme == 'wss' and (host == 'discord.gg' or host.endswith('.discord.gg')):
        return True
    return allow_insecure_loopback and p.scheme == 'ws' and _is_loopback(host)


class Gateway:
    """One gateway session kept alive: HELLO, heartbeats (first one jittered, an unacknowledged one ends the
    connection), IDENTIFY with intents 0 or RESUME, op 7 reconnect, op 9 invalid session, reconnects with backoff.
    Each INTERACTION_CREATE's payload goes to `on_interaction`; nothing else is acted on."""

    def __init__(self, cfg, http, on_interaction, on_ready=None, connect=WebSocket.connect,
                 allow_insecure_loopback=False, backoff_base=1.0, backoff_max=60.0, invalid_session_wait=(1, 5)):
        self.cfg = cfg
        self.http = http
        self.on_interaction = on_interaction
        self.on_ready = on_ready
        self.connect = connect
        self.insecure = allow_insecure_loopback
        self.backoff_base = backoff_base
        self.backoff_max = backoff_max
        self.invalid_session_wait = invalid_session_wait
        self.session_id = None
        self.resume_url = None
        self.seq = None
        self.application_id = None
        self._url = None
        self._stop = threading.Event()

    def stop(self):
        self._stop.set()

    def gateway_url(self):
        status, body = rest_call(self.http, 'GET', f'{API}/gateway/bot', token=self.cfg.token)
        if status in (401, 403):
            raise FatalGateway(4004)
        if status != 200 or not isinstance(body, dict) or not isinstance(body.get('url'), str):
            raise GatewayError(f'GET /gateway/bot answered {status}')
        if not _gateway_host_ok(body['url'], self.insecure):
            raise GatewayError('the gateway URL is not a Discord host')
        limit = body.get('session_start_limit') or {}
        if limit.get('remaining') == 0:
            wait = min(float(limit.get('reset_after', 60000)) / 1000, 3600)
            LOG.warning('no session starts left; waiting %d s', wait)
            self._stop.wait(wait)
        return body['url']

    def _wait(self, seconds):
        self._stop.wait(seconds)

    def run(self):
        """Until stop(): connect, keep the session, reconnect. Raises FatalGateway on a close retrying cannot fix."""
        failures = 0
        while not self._stop.is_set():
            if failures:
                delay = min(self.backoff_base * 2 ** (failures - 1), self.backoff_max)
                self._wait(delay * (0.5 + random.random() / 2))
                if self._stop.is_set():
                    break
            try:
                if self.session_id and self.resume_url:
                    url = self.resume_url
                else:
                    if self._url is None:
                        self._url = self.gateway_url()
                    url = self._url
                reached = self._connection(url)
                failures = 0 if reached else failures + 1
            except FatalGateway:
                raise
            except (WsError, OSError, GatewayError, ValueError) as e:
                failures += 1
                self._url = None if failures > 2 else self._url
                LOG.warning('gateway connection failed (%s); retry %d', type(e).__name__, failures)

    def _send(self, ws, op, d):
        ws.send_text(json.dumps({'op': op, 'd': d}))

    def _connection(self, url):
        """One websocket connection. Returns True when it reached READY or RESUMED (the backoff resets)."""
        ws = self.connect(url.rstrip('/') + GATEWAY_QUERY if '?' not in url else url,
                          allow_insecure_loopback=self.insecure)
        reached = False
        try:
            hello = json.loads(ws.recv(30))
            if hello.get('op') != 10:
                raise GatewayError('no HELLO')
            interval = float(hello['d']['heartbeat_interval']) / 1000
            next_beat = time.monotonic() + interval * random.random()
            acked = True
            if self.session_id:
                self._send(ws, 6, {'token': self.cfg.token, 'session_id': self.session_id, 'seq': self.seq})
            else:
                self._send(ws, 2, {'token': self.cfg.token, 'intents': 0,
                                   'properties': {'os': platform.system().lower() or 'linux',
                                                  'browser': 'bezgelor-status-bot', 'device': 'bezgelor-status-bot'}})
            while not self._stop.is_set():
                now = time.monotonic()
                if now >= next_beat:
                    if not acked:
                        LOG.warning('heartbeat not acknowledged; reconnecting')
                        ws.close(4000, 'zombie')                # not 1000/1001: the session stays resumable
                        return reached
                    self._send(ws, 1, self.seq)
                    acked = False
                    next_beat = now + interval
                try:
                    raw = ws.recv(min(max(next_beat - time.monotonic(), 0.01), 0.5))
                except WsTimeout:
                    continue
                msg = json.loads(raw)
                op = msg.get('op')
                if op == 0:
                    if isinstance(msg.get('s'), int):
                        self.seq = msg['s']
                    t, d = msg.get('t'), msg.get('d') or {}
                    if t == 'READY':
                        self.session_id = d.get('session_id')
                        resume = d.get('resume_gateway_url')
                        self.resume_url = resume if isinstance(resume, str) and _gateway_host_ok(
                            resume, self.insecure) else None
                        app = (d.get('application') or {}).get('id')
                        self.application_id = app if isinstance(app, str) and SNOWFLAKE.fullmatch(app) else None
                        if self.on_ready and self.application_id:
                            self.on_ready(self.application_id)
                        reached = True
                        LOG.info('gateway ready')
                    elif t == 'RESUMED':
                        reached = True
                        LOG.info('gateway resumed')
                    elif t == 'INTERACTION_CREATE' and isinstance(d, dict):
                        self.on_interaction(d)
                elif op == 1:
                    self._send(ws, 1, self.seq)
                elif op == 11:
                    acked = True
                elif op == 7:
                    LOG.info('gateway asked to reconnect')
                    ws.close(4000, 'reconnect')
                    return True
                elif op == 9:
                    if not msg.get('d'):
                        self.session_id = self.resume_url = self.seq = None
                    LOG.info('invalid session (%s)', 'resumable' if msg.get('d') else 'identify again')
                    ws.close(4000, 'invalid session')
                    self._wait(random.uniform(*self.invalid_session_wait))
                    return True
            ws.close(1000, 'stopping')
            return reached
        except WsClosed as e:
            ws.close()
            if e.code in FATAL_CLOSES:
                LOG.error('gateway closed with %d: check the token and the intents (README.md)', e.code)
                raise FatalGateway(e.code)
            if e.code in FRESH_CLOSES:
                self.session_id = self.resume_url = self.seq = None
            LOG.warning('gateway closed (%d)', e.code)
            return reached
        except BaseException:
            ws.close(4000)
            raise


# -- answering -------------------------------------------------------------------------------------------------

STATUS_WORDS = {'ok': 'online (ok)', 'degraded': 'online (degraded)', 'down': 'down'}
LISTENER_WORDS = {'up', 'down', 'disabled'}
BUILD = re.compile(r'[A-Za-z0-9._+-]{1,40}')
NOT_ANSWERING = 'the server is not answering'
TOO_MANY = 'Too many requests; try again in a minute.'
DENIED = 'You do not have access to this command.'
OWNER_RETRY_SECONDS = 600


def summarize(report):
    """The only fields a reply may use, each checked: a status word, a build id, whole seconds, three listener
    words and one count. Everything else in the report (names, alerts, errors) is dropped here."""
    if not isinstance(report, dict):
        return None
    out = {'status': report.get('status') if report.get('status') in STATUS_WORDS else 'unknown'}
    build = report.get('build')
    out['build'] = build if isinstance(build, str) and BUILD.fullmatch(build) else 'unknown'
    up = report.get('uptime_seconds')
    out['uptime'] = up if isinstance(up, int) and not isinstance(up, bool) and up >= 0 else None
    listeners = report.get('listeners') if isinstance(report.get('listeners'), dict) else {}
    out['listeners'] = {}
    for name in ('auth', 'realm', 'world'):
        st = (listeners.get(name) or {}).get('status') if isinstance(listeners.get(name), dict) else None
        out['listeners'][name] = st if st in LISTENER_WORDS else 'unknown'
    zones = report.get('zones') if isinstance(report.get('zones'), dict) else {}
    players = zones.get('players')
    out['players'] = players if isinstance(players, int) and not isinstance(players, bool) and players >= 0 else None
    return out


def fetch_health(http, base_url):
    """The summary of `<base>/health`, or None when it does not answer with a health report (that is the status)."""
    try:
        status, _h, body = http('GET', base_url + '/health', {'User-Agent': USER_AGENT, 'Accept': 'application/json'},
                                None, HEALTH_TIMEOUT)
    except (OSError, ValueError, urllib.error.URLError):
        return None
    if status not in (200, 503) or len(body) > MAX_HEALTH_BYTES:
        return None
    try:
        return summarize(json.loads(body))
    except ValueError:
        return None


def uptime_text(seconds):
    d, rem = divmod(seconds, 86400)
    h, rem = divmod(rem, 3600)
    m = rem // 60
    if d:
        return f'{d} d {h} h {m} min'
    if h:
        return f'{h} h {m} min'
    return f'{m} min'


def status_text(live, ptr, ptr_configured):
    if live is None:
        lines = [f'Bezgelor: {NOT_ANSWERING}.']
    else:
        lines = [f"Bezgelor: {STATUS_WORDS.get(live['status'], 'unknown')}", f"Build: {live['build']}"]
        if live['uptime'] is not None:
            lines.append(f"Uptime: {uptime_text(live['uptime'])}")
        lines.append('Listeners: ' + ', '.join(f'{n} {live["listeners"][n]}' for n in ('auth', 'realm', 'world')))
    if ptr_configured:
        lines.append(f'PTR: {NOT_ANSWERING}' if ptr is None
                     else f"PTR: {STATUS_WORDS.get(ptr['status'], 'unknown')}")
    return '\n'.join(lines)


def players_line(label, snap):
    if snap is None:
        return f'{label}: {NOT_ANSWERING}'
    if snap['players'] is None:
        return f'{label}: player count unavailable'
    n = snap['players']
    return f"{label}: {n} {'player' if n == 1 else 'players'} online"


def players_text(live, ptr, ptr_configured):
    lines = [players_line('Bezgelor', live)]
    if ptr_configured:
        lines.append(players_line('PTR', ptr))
    return '\n'.join(lines)


# -- /records ---------------------------------------------------------------------------------------------------
#
# Two constant queries, run by `psql` as a SELECT-only role (README.md, "/records"); nothing from Discord ever
# reaches them. Each prints rows of four tab-separated fields: kind, UTC day, metric, count. Days are UTC days.
#
# The metrics, verified against the production event store (2026-12-06):
#   logins       session.login: a password login at the auth server (not session.connected, a bare TCP accept)
#   created      character.created (matches characters.inserted_at day by day)
#   quests       quest.completed
#   kills        combat.kill: one row per creature killed by players
#   dungeon_bosses, expedition_bosses, raid_bosses
#                encounter.defeated of a creature BOSSES lists for that world: distinct (world, instance, creature) a
#                day, so a wipe and a re-kill in one run, or several rows of one fight, count once
#   deaths       combat.death: one row per player death (creature, environment or player killer)
#   levels       character.level_up: one row per level (every row so far is one level)
#   money_in     currency.changed in the player's money (character currency 1, which the database and the event
#                store call "credits"; amounts are copper, 10,000 copper = 1 gold) with a positive amount, without
#                the transfers between players (mail, trade, cod): loot, vendor sales, salvage, quest and reward
#                money. Loot, vendor and salvage rows carry the currency in subject_id; quest and reward rows carry
#                it as data.currency_type with subject_id NULL.
#   money_out    the negative ones, without the transfers (mail_send, trade, cod): vendor purchases and buybacks,
#                repairs, taxis and transport, abilities, housing, costumes and dyes, market and postage fees
#   mails        mail.sent with kind player (the system mails, rewards and returns, are left out)
#   events       public_event.finished: one row per player finishing a public event (there is no run id)
#   players      world.online in event_rollups: the highest number of players online in a minute of the day

METRICS = (
    ('logins', '🔑', 'Logins'),
    ('created', '🆕', 'New characters'),
    ('quests', '📜', 'Quests completed'),
    ('kills', '🗡️', 'Creatures defeated'),
    ('dungeon_bosses', '⚔️', 'Dungeon bosses defeated'),
    ('expedition_bosses', '🏹', 'Expedition and adventure bosses defeated'),
    ('raid_bosses', '🐉', 'Raid bosses defeated'),
    ('deaths', '💀', 'Player deaths'),
    ('levels', '⬆️', 'Level-ups'),
    ('money_in', '💰', 'Gold earned'),
    ('money_out', '💸', 'Gold spent'),
    ('mails', '📬', 'Player mails sent'),
    ('events', '🎪', 'Public events finished (per player)'),
)
METRIC_KEYS = tuple(k for k, _e, _l in METRICS)
MONEY_KEYS = ('money_in', 'money_out')
DATABASE_MONEY_NAME = 'credits'      # what the database and the event store call currency 1; never in a reply
# A count begins on its first day above zero, except the bosses: zero is a real answer for them (raids), and
# encounter.defeated began with the combat events, on the first day of combat.kill.
COUNTED_SINCE = {'dungeon_bosses': 'kills', 'expedition_bosses': 'kills', 'raid_bosses': 'kills'}
MONEY_NOTE = ('💡 Earned: loot, quest rewards, vendor sales. Spent: purchases, repairs, travel, abilities, fees. '
              'Gold passed between players is left out.')
DISCORD_LIMIT = 2000
TOTALS = (('quests', '📜', 'Quests completed'), ('kills', '🗡️', 'Creatures defeated'),
          ('dungeon_bosses', '⚔️', 'Dungeon bosses defeated'),
          ('expedition_bosses', '🏹', 'Expedition and adventure bosses defeated'),
          ('raid_bosses', '🐉', 'Raid bosses defeated'),
          ('deaths', '💀', 'Player deaths'), ('levels', '⬆️', 'Levels gained'))

# The bosses counted by /records: (world id, instance, boss creature ids, normal and veteran), derived from the
# instance data (apps/bezgelor_data/priv/data/instances/*.json): every encounter with role "boss" (Stormtalon's Lair
# gives no roles: its three bosses, not its two "(optional, random)" minibosses), creature_id and the creatures of
# multi-unit fights. Group "dungeon": the classic five-player dungeons (kind dungeon); "expedition": expeditions and
# adventures; "raid": raids. Micro instances, the
# tutorials (the new player experience, world 3460), PvP maps and open-world bosses are not instances of either.
# Ordinary enemies a script runs as encounters (Fragment Zero's waves) are not bosses. A test checks this against
# the data both ways; regenerate it when the data changes.
BOSSES = {
    'dungeon': (
        (382, 'stormtalons-lair', (17160, 17163, 17166, 32703, 33405, 33406)),
        (1263, 'skullcano', (24475, 24486, 24489, 24893, 24894, 24895)),
        (1271, 'sanctuary-of-the-swordmaiden', (28599, 28600, 28720, 28721, 28727, 28728, 28732, 28733, 28735, 28736)),
        (1336, 'ruins-of-kel-voreth', (32531, 32533, 32534, 32535, 32536, 32539)),
        (2980, 'ultimate-protogames', (61417, 61463, 61468, 62010, 62324, 62428, 62575, 62902, 63319, 65794)),
        (3173, 'protogames-academy', (67475, 67594, 67663, 67668, 67757, 67944, 68096, 71082, 71203, 71205, 71209, 71226, 71319, 71538)),
    ),
    'expedition': (
        (1149, 'hycrest-insurrection', (17928, 18445, 23503, 48373, 48613, 48617, 48778, 50758)),
        (1181, 'malgrave-trail', (19665, 19818, 20584, 20814, 20828, 34427)),
        (1232, 'infestation', (26833, 69019)),
        (1233, 'siege-of-tempest-refuge', (21544, 21545, 21546, 21547, 21549, 21550, 21551, 21552, 21557, 22166, 22167, 22168, 22169, 22170, 22171, 22176, 22199, 22244, 51576, 51577, 51578, 51579, 51580, 51582, 51583, 51584, 51590)),
        (1319, 'outpost-m-13', (23455, 23513, 69078)),
        (1323, 'crimelords-of-whitevale', (23801, 23809, 23832, 40311, 40406, 52091, 52097, 52102, 52186, 52187, 68151, 68152)),
        (1393, 'war-of-the-wilds', (25952, 25956, 25958, 25967, 25968, 25970, 52497, 52498, 52499)),
        (1627, 'rage-logic', (32326, 69099)),
        (2149, 'space-madness', (46483, 46889, 48107, 48353, 69153, 69162, 69170, 69204)),
        (2183, 'the-gauntlet', (48554, 69305)),
        (2188, 'deep-space-exploration', (48703, 48704, 69267, 69299)),
        (3176, 'bay-of-betrayal', (67701, 68206, 68207)),
        (3180, 'fragment-zero', (67522, 67526, 67527, 67528, 69088, 69635, 69664, 69672, 69673, 69674)),
        (3404, 'evil-from-the-ether', (71037, 71039, 71287, 71288)),
    ),
    'raid': (
        (1333, 'datascape', (30495, 30496, 30497, 30498, 30499, 30500, 30501, 30502, 30503, 30504, 30505, 46320, 48041, 48213, 48719, 48720, 48724, 48725, 48907)),
        (1462, 'genetic-archives', (49198, 49395, 52963, 52964, 52968, 52969, 52970, 52971, 52974, 53608, 54027, 54029, 54030, 54031, 54032, 54629, 58345, 62881, 63344)),
        (3032, 'redmoon-terror', (65758, 65759, 65800, 65997, 65998, 66083, 66084, 66085, 66154, 66165, 66231, 66233, 66234, 68655, 72758, 73622)),
        (3040, 'initialization-core-y83', (50423, 50472, 50979)),
    ),
}

_DAILY = """SELECT to_char(w.d, 'YYYY-MM-DD'), m.k, m.v FROM (
  SELECT (occurred_at AT TIME ZONE 'UTC')::date AS d,
    count(*) FILTER (WHERE type = 'session.login') AS logins,
    count(*) FILTER (WHERE type = 'character.created') AS created,
    count(*) FILTER (WHERE type = 'quest.completed') AS quests,
    count(*) FILTER (WHERE type = 'combat.kill') AS kills,
    count(*) FILTER (WHERE type = 'combat.death') AS deaths,
    count(*) FILTER (WHERE type = 'character.level_up') AS levels,
    coalesce(sum(amount) FILTER (WHERE type = 'currency.changed' AND amount > 0 AND character_id IS NOT NULL
      AND ((subject_type = 'currency' AND subject_id = 1) OR (subject_id IS NULL AND data->>'currency_type' = '1'))
      AND coalesce(data->>'source', '') NOT IN ('mail', 'trade', 'cod')), 0)::bigint AS money_in,
    coalesce(-sum(amount) FILTER (WHERE type = 'currency.changed' AND amount < 0 AND character_id IS NOT NULL
      AND ((subject_type = 'currency' AND subject_id = 1) OR (subject_id IS NULL AND data->>'currency_type' = '1'))
      AND coalesce(data->>'sink', '') NOT IN ('mail_send', 'trade', 'cod')), 0)::bigint AS money_out,
    count(*) FILTER (WHERE type = 'mail.sent' AND data->>'kind' = 'player') AS mails,
    count(*) FILTER (WHERE type = 'public_event.finished') AS events
  FROM game_events
  WHERE type IN ('session.login', 'character.created', 'quest.completed', 'combat.kill', 'combat.death',
                 'character.level_up', 'currency.changed', 'mail.sent', 'public_event.finished')
    AND occurred_at RANGE
  GROUP BY 1
) w LEFT JOIN (
  SELECT (occurred_at AT TIME ZONE 'UTC')::date AS d,
    count(DISTINCT (world_id, instance_id, data->>'creature_id'))
      FILTER (WHERE (world_id, data->>'creature_id') IN (DUNGEON_PAIRS)) AS dungeon_bosses,
    count(DISTINCT (world_id, instance_id, data->>'creature_id'))
      FILTER (WHERE (world_id, data->>'creature_id') IN (EXPEDITION_PAIRS)) AS expedition_bosses,
    count(DISTINCT (world_id, instance_id, data->>'creature_id'))
      FILTER (WHERE (world_id, data->>'creature_id') IN (RAID_PAIRS)) AS raid_bosses
  FROM game_events
  WHERE type = 'encounter.defeated' AND occurred_at RANGE
  GROUP BY 1
) b ON b.d = w.d CROSS JOIN LATERAL (VALUES ('logins', w.logins), ('created', w.created), ('quests', w.quests),
  ('kills', w.kills), ('dungeon_bosses', coalesce(b.dungeon_bosses, 0)),
  ('expedition_bosses', coalesce(b.expedition_bosses, 0)), ('raid_bosses', coalesce(b.raid_bosses, 0)),
  ('deaths', w.deaths),
  ('levels', w.levels), ('money_in', w.money_in), ('money_out', w.money_out), ('mails', w.mails),
  ('events', w.events)) m(k, v)"""


def boss_pairs(group):
    """The (world, creature) list of one BOSSES group, as SQL: constant text built from the table."""
    return ', '.join(f"({w}, '{c}')" for w, _s, ids in BOSSES[group] for c in ids)


for _group in BOSSES:
    _DAILY = _DAILY.replace(_group.upper() + '_PAIRS', boss_pairs(_group))
_PEAKS = """SELECT to_char((minute AT TIME ZONE 'UTC')::date, 'YYYY-MM-DD'), 'players', max(max)::bigint
FROM event_rollups
WHERE type = 'world.online' AND scope = 'global' AND field = 'players' AND minute RANGE
GROUP BY 1"""
_TODAY = "((now() AT TIME ZONE 'UTC')::date)::timestamp AT TIME ZONE 'UTC'"
_EIGHT_DAYS_AGO = "((now() AT TIME ZONE 'UTC')::date - 8)::timestamp AT TIME ZONE 'UTC'"
_HEAD = """SET default_transaction_read_only = on;
SET statement_timeout = '8s';
"""

# Every command, cached 60 s: the UTC days from 8 days ago to now (yesterday, the day before, and yesterday's
# weekday a week earlier), pruned to the recent partitions.
RECENT_SQL = ('-- bezgelor records: recent\n' + _HEAD
              + "SELECT 'today', to_char((now() AT TIME ZONE 'UTC')::date, 'YYYY-MM-DD'), '', 0;\n"
              + "SELECT 'day', d.* FROM (" + _DAILY.replace('RANGE', '>= ' + _EIGHT_DAYS_AGO) + ') d;\n'
              + "SELECT 'peak', p.* FROM (" + _PEAKS.replace('RANGE', '>= ' + _EIGHT_DAYS_AGO) + ') p;\n')
# Every 10 minutes, and when the UTC day changes: every complete day before today (best days, totals, when each
# count began) and the longest login streak still running (account_daily_logins counts UTC days too).
HISTORY_SQL = ('-- bezgelor records: history\n' + _HEAD
               + "SELECT 'hday', d.* FROM (" + _DAILY.replace('RANGE', '< ' + _TODAY) + ') d;\n'
               + "SELECT 'hpeak', p.* FROM (" + _PEAKS.replace('RANGE', '< ' + _TODAY) + ') p;\n'
               + "SELECT 'streak', '', 'running', coalesce(max(streak_days), 0) FROM account_daily_logins "
               + "WHERE last_login_on >= (now() AT TIME ZONE 'UTC')::date - 1;\n")
RECORDS_QUERIES = (RECENT_SQL, HISTORY_SQL)
PSQL_ARGS = ('-X', '-q', '-A', '-t', '-F', '\t', '-v', 'ON_ERROR_STOP=1', '-f', '-')
RECENT_SECONDS = 60
HISTORY_SECONDS = 600
PSQL_TIMEOUT = 20
RECORDS_UNAVAILABLE = 'Bezgelor records are unavailable right now.'
ROW_KINDS = {'today', 'day', 'peak', 'hday', 'hpeak', 'streak'}
DAY = re.compile(r'\d{4}-\d{2}-\d{2}')
COUNT = re.compile(r'-?\d{1,18}')


class RecordsError(Exception):
    pass


def records_connection(cfg):
    return ('-h', cfg.records_socket_dir, '-d', cfg.records_database, '-U', cfg.records_role)


def parse_rows(out):
    """psql's output as [(kind, date or None, metric, int)]. Anything else than the shapes the two queries print
    refuses the whole answer: a reply is built from these counts only."""
    rows = []
    for raw in out.splitlines():
        if not raw.strip():
            continue
        parts = raw.split('\t')
        if len(parts) != 4:
            raise RecordsError('unexpected row')
        kind, day, key, value = parts
        if kind not in ROW_KINDS or not COUNT.fullmatch(value):
            raise RecordsError('unexpected row')
        if kind in ('day', 'hday') and key not in METRIC_KEYS or kind in ('peak', 'hpeak') and key != 'players':
            raise RecordsError('unexpected row')
        if kind == 'streak':
            d = None
        else:
            if not DAY.fullmatch(day):
                raise RecordsError('unexpected row')
            try:
                d = datetime.date.fromisoformat(day)
            except ValueError:
                raise RecordsError('unexpected row')
        rows.append((kind, d, key, int(value)))
    return rows


class Records:
    """Runs the two queries through psql, as the bot's own OS user over the local socket (peer authentication: no
    password anywhere), read only by the role's grants and settings, by PGOPTIONS and by the SET in each script, and
    keeps the rows: the recent ones for 60 s, the history for 10 minutes or until the UTC day changes. A failure is
    never cached."""

    def __init__(self, psql, connection, clock, run=subprocess.run):
        self.psql = psql
        self.connection = connection      # ('-h', socket dir, '-d', database, '-U', role)
        self.clock = clock
        self.run = run
        self.recent = None      # (time, rows)
        self.history = None     # (time, today, rows)

    def query(self, sql):
        env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'LC_ALL': 'C.UTF-8', 'PGCONNECT_TIMEOUT': '5',
               'PGAPPNAME': 'bezgelor-status-bot',
               'PGOPTIONS': '-c default_transaction_read_only=on -c statement_timeout=8000'}
        try:
            r = self.run([self.psql, *self.connection, *PSQL_ARGS], input=sql, capture_output=True, text=True, timeout=PSQL_TIMEOUT,
                         env=env)
        except (OSError, subprocess.SubprocessError) as e:
            raise RecordsError(type(e).__name__)
        if r.returncode != 0:
            raise RecordsError(f'psql exited {r.returncode}')     # its stderr may name the host: never logged
        return parse_rows(r.stdout)

    def rows(self):
        now = self.clock()
        if self.recent is None or now - self.recent[0] >= RECENT_SECONDS:
            self.recent = (now, self.query(RECENT_SQL))
        recent = self.recent[1]
        today = next((d for k, d, _m, _v in recent if k == 'today'), None)
        if today is None:
            self.recent = None
            raise RecordsError('no date')
        if self.history is None or now - self.history[0] >= HISTORY_SECONDS or self.history[1] != today:
            self.history = (now, today, self.query(HISTORY_SQL))
        return today, recent, self.history[2]

    def text(self):
        try:
            today, recent, history = self.rows()
            return records_text(build_records(today, recent, history))
        except RecordsError as e:
            LOG.warning('records unavailable (%s)', e)
            return RECORDS_UNAVAILABLE


def _since_first(series, first, day):
    """The count of `day`: None before the first day with data, 0 for a day without rows after it."""
    if first is None or day < first:
        return None
    return series.get(day, 0)


def build_records(today, recent, history):
    """Everything the reply shows, from the rows of the two queries."""
    day = collections.defaultdict(dict)       # metric -> {date: count}, the recent days
    hday = collections.defaultdict(dict)      # metric -> {date: count}, every complete day
    peak, hpeak, streak = {}, {}, None
    for kind, d, key, v in recent + history:
        if kind == 'day':
            day[key][d] = v
        elif kind == 'hday':
            hday[key][d] = v
        elif kind == 'peak':
            peak[d] = v
        elif kind == 'hpeak':
            hpeak[d] = v
        elif kind == 'streak':
            streak = v
    one = datetime.timedelta(days=1)
    yesterday = today - one
    model = {'today': today, 'yesterday': yesterday, 'week_before': yesterday - 7 * one, 'lines': [],
             'totals': [], 'streak': streak}

    peaks_all = dict(hpeak)
    peaks_all.update({d: v for d, v in peak.items() if d >= today - 8 * one})
    first_peak = min((d for d, v in peaks_all.items() if v > 0), default=None)
    model['peak_today'] = peak.get(today) if today in peak else None
    model['peak_yesterday'] = _since_first(peaks_all, first_peak, yesterday)
    model['peak_week'] = _since_first(peaks_all, first_peak, today - 7 * one)
    best = max(peaks_all.values(), default=0)
    model['peak_best'] = (best, min(d for d, v in peaks_all.items() if v == best)) if best > 0 else None

    for key, emoji, label in METRICS:
        series = dict(hday[key])
        series.update(day[key])
        began = dict(hday[COUNTED_SINCE.get(key, key)])
        began.update(day[COUNTED_SINCE.get(key, key)])
        first = min((d for d, v in began.items() if v > 0 and d < today), default=None)
        value = _since_first(series, first, yesterday)
        prior = [(v, d) for d, v in series.items() if first is not None and first <= d < yesterday]
        prior_best = max(prior, key=lambda p: (p[0], -p[1].toordinal()), default=None)
        model['lines'].append({
            'key': key, 'emoji': emoji, 'label': label, 'value': value,
            'dod': _since_first(series, first, yesterday - one),
            'wow': _since_first(series, first, yesterday - 7 * one),
            'best': prior_best})
    for key, emoji, label in TOTALS:
        through_yesterday = sum(hday[key].values())
        now = through_yesterday + day[key].get(today, 0)
        before = through_yesterday - hday[key].get(yesterday, 0)
        model['totals'].append({'key': key, 'emoji': emoji, 'label': label, 'value': now,
                                'milestone': milestone(before, now)})
    return model


def milestone(before, now):
    """The largest round number passed going from `before` to `now`: a multiple of the largest power of ten not
    above `now` (40,000 for 40,060; 200,000 for 201,500), or None."""
    if now < 10 or now <= before:
        return None
    step = 10 ** (len(str(now)) - 1)
    m = now // step * step
    return m if before < m else None


def num(n):
    return f'{n:,}'


def day_text(d):
    return f'{d:%a} {d.day} {d:%b}'


def change(value, prev):
    if prev is None:
        return 'no data yet'
    if value == prev:
        return '➖'
    if prev == 0:
        return '🔼 from 0'
    if value >= 10 * prev:
        return f'🔼 ×{num(round(value / prev))}'
    pct = round(abs(value - prev) * 100 / prev)
    pct_text = f'{pct}%' if pct else '<1%'
    return f'🔼 +{pct_text}' if value > prev else f'🔽 −{pct_text}'


def gold(copper):
    """Money as players see it: whole gold from 1 gold up (10,000 copper), silver below that, copper below 1 silver."""
    if copper >= 10000:
        return f'{num(copper // 10000)} gold'
    if copper >= 100:
        return f'{copper // 100} silver'
    return f'{copper} copper'


def amount(key, value):
    return gold(value) if key in MONEY_KEYS else num(value)


def best_text(value, best, key=None):
    if best is None:
        return '🏆 first record'
    if value > best[0]:
        return '🏆 new best'
    if value == best[0] and value > 0:
        return '🏆 equals the best'
    if best[0] == 0:
        return '🏆 none yet'
    return f'🏆 best {amount(key, best[0])} ({day_text(best[1])})'


def records_text(m):
    def opt(v):
        return f'**{num(v)}**' if v is not None else 'no data yet'

    lines = ['📊 **Bezgelor records** (UTC days)',
             f"👥 Today so far: {opt(m['peak_today'])} players at the peak · yesterday {opt(m['peak_yesterday'])} · "
             f"same day last week {opt(m['peak_week'])}"]
    if m['peak_best']:
        v, d = m['peak_best']
        lines.append(f'🏆 All-time peak: **{num(v)}** on {day_text(d)}'
                     + (' (today!)' if d == m['today'] else ''))
    lines += ['', f"📅 **{day_text(m['yesterday'])}** vs the day before (day-over-day, DoD) and vs "
                  f"{day_text(m['week_before'])} (week-over-week, WoW)"]
    for ln in m['lines']:
        if ln['value'] is None:
            lines.append(f"{ln['emoji']} {ln['label']}: no data yet")
            continue
        lines.append(f"{ln['emoji']} {ln['label']}: **{amount(ln['key'], ln['value'])}** · "
                     f"DoD {change(ln['value'], ln['dod'])} · WoW {change(ln['value'], ln['wow'])} · "
                     f"{best_text(ln['value'], ln['best'], ln['key'])}")
    lines += [MONEY_NOTE, '', '📚 **All time** (since each count began)']
    for t in m['totals']:
        crossed = f" · 🎉 passed **{num(t['milestone'])}** since yesterday" if t.get('milestone') else ''
        lines.append(f"{t['emoji']} {t['label']} (all time): **{num(t['value'])}**{crossed}")
    if m['streak'] is not None:
        n = m['streak']
        lines.append(f"🔥 Longest login streak running: **{n} {'day' if n == 1 else 'days'}**")
    return fit(lines)


def discord_length(text):
    """Length as Discord may count it, in UTF-16 units (an emoji is two): the safe measure for its limit."""
    return len(text.encode('utf-16-le')) // 2


def fit(lines):
    """The reply within Discord's 2,000: without the money note, then without the repeated "(all time)", and as a
    last resort cut at a whole line with an ellipsis. Only very large numbers need it."""
    text = '\n'.join(lines)
    if discord_length(text) <= DISCORD_LIMIT:
        return text
    lines = [ln for ln in lines if ln != MONEY_NOTE]
    text = '\n'.join(lines)
    if discord_length(text) <= DISCORD_LIMIT:
        return text
    lines = [ln.replace(' (all time):', ':') for ln in lines]
    while discord_length('\n'.join(lines + ['\u2026'])) > DISCORD_LIMIT:
        lines.pop()
    return '\n'.join(lines + ['\u2026'])


class RateLimiter:
    def __init__(self, user_limit, global_limit, clock):
        self.user_limit, self.global_limit, self.clock = user_limit, global_limit, clock
        self.users = {}
        self.all = collections.deque()

    @staticmethod
    def _prune(q, window, now):
        while q and q[0] <= now - window:
            q.popleft()

    def allow(self, user, cost=1):
        """`cost` counts against the user's limit (a /records is 2); the global limit counts attempts."""
        now = self.clock()
        self._prune(self.all, self.global_limit[1], now)
        if len(self.all) >= self.global_limit[0]:
            return False
        if len(self.users) > 10000:
            self.users = {u: q for u, q in self.users.items() if q and q[-1] > now - self.user_limit[1]}
        q = self.users.setdefault(user, collections.deque())
        self._prune(q, self.user_limit[1], now)
        if len(q) + cost > self.user_limit[0]:
            return False
        q.extend([now] * cost)
        self.all.append(now)
        return True


class Bot:
    """Decides whether an interaction is answered and answers it. `handle` returns the command answered, 'limited',
    or None when the interaction was ignored."""

    def __init__(self, cfg, http, clock=time.monotonic, verbose=False):
        self.cfg = cfg
        self.rest = http
        self.health_http = urllib_http
        self.clock = clock
        self.verbose = verbose
        self.application_id = None
        self.owner_id = None
        self.owner_tried = None
        self.limiter = RateLimiter(cfg.user_limit, cfg.global_limit, clock)
        self.cache = {}
        self.records = Records(cfg.records_psql, records_connection(cfg), clock)
        self.counts = collections.Counter()
        self.lock = threading.Lock()

    def set_application_id(self, app_id):
        self.application_id = app_id

    def snapshot(self, base_url):
        """(summary or None, came from the cache)."""
        hit = self.cache.get(base_url)
        if hit and self.clock() - hit[0] < CACHE_SECONDS:
            return hit[1], True
        snap = fetch_health(self.health_http, base_url)
        self.cache[base_url] = (self.clock(), snap)
        return snap, False

    def _cached(self, base_url):
        hit = self.cache.get(base_url)
        return bool(hit) and self.clock() - hit[0] < CACHE_SECONDS

    def accepts(self, d):
        if not isinstance(d, dict) or d.get('type') != 2:
            return None
        if d.get('guild_id') != self.cfg.guild_id:
            return None
        if self.application_id is not None and d.get('application_id') != self.application_id:
            return None
        if not SNOWFLAKE.fullmatch(str(d.get('id', ''))) or not ITOKEN.fullmatch(str(d.get('token', ''))):
            return None
        data = d.get('data') if isinstance(d.get('data'), dict) else {}
        if data.get('type', 1) != 1 or data.get('name') not in COMMANDS:
            return None
        user = ((d.get('member') or {}).get('user') or {}).get('id')
        if not isinstance(user, str) or not SNOWFLAKE.fullmatch(user):
            return None
        return data['name'], user

    def guild_owner(self):
        """The guild's owner id, fetched once (GET /guilds/{id}) and kept. A failed fetch is retried at most every
        10 minutes; until it succeeds the owner is matched by the explicit lists only (fail closed)."""
        if self.owner_id:
            return self.owner_id
        now = self.clock()
        if self.owner_tried is not None and now - self.owner_tried < OWNER_RETRY_SECONDS:
            return None
        self.owner_tried = now
        try:
            status, body = rest_call(self.rest, 'GET', f'{API}/guilds/{self.cfg.guild_id}', token=self.cfg.token,
                                     timeout=2)
        except (OSError, urllib.error.URLError) as e:
            LOG.warning('guild owner lookup failed (%s); the explicit lists only', type(e).__name__)
            return None
        owner = body.get('owner_id') if isinstance(body, dict) else None
        if status != 200 or not isinstance(owner, str) or not SNOWFLAKE.fullmatch(owner):
            LOG.warning('guild owner lookup failed (HTTP %d); the explicit lists only', status)
            return None
        self.owner_id = owner
        return owner

    def authorized(self, d, user):
        """The bot's own check, whatever Discord's command permissions say: a role in DISCORD_ALLOWED_ROLE_IDS
        (from the interaction's member.roles), a user in DISCORD_ADMIN_USER_IDS, or the guild owner. Nobody when
        neither list is set."""
        cfg = self.cfg
        if not cfg.allowed_role_ids and not cfg.admin_user_ids:
            return False
        if user in cfg.admin_user_ids:
            return True
        roles = (d.get('member') or {}).get('roles')
        if isinstance(roles, list) and any(isinstance(r, str) and r in cfg.allowed_role_ids for r in roles):
            return True
        owner = self.guild_owner()
        return owner is not None and user == owner

    def handle(self, d):
        with self.lock:
            accepted = self.accepts(d)
            if accepted is None:
                self.counts['ignored'] += 1
                return None
            name, user = accepted
            callback = f"{API}/interactions/{d['id']}/{d['token']}/callback"
            if not self.limiter.allow(user, COMMAND_COST.get(name, 1)):   # denied attempts count too
                self.counts['limited'] += 1
                self._post(callback, {'type': 4, 'data': {'content': TOO_MANY, 'flags': 64,
                                                          'allowed_mentions': {'parse': []}}})
                return 'limited'
            if not self.authorized(d, user):
                self.counts['denied'] += 1
                if self.verbose:
                    LOG.info('denied user id %s', user)
                self._post(callback, {'type': 4, 'data': {'content': DENIED, 'flags': 64,
                                                          'allowed_mentions': {'parse': []}}})
                return 'denied'
            if name == 'records':
                deferred = True                                # the queries may take more than Discord's 3 s
                self._post(callback, {'type': 5})
                text = self.records.text()
            else:
                urls = [self.cfg.health_url] + ([self.cfg.ptr_health_url] if self.cfg.ptr_health_url else [])
                deferred = not all(self._cached(u) for u in urls)
                if deferred:
                    self._post(callback, {'type': 5})
                live, _ = self.snapshot(self.cfg.health_url)
                ptr = self.snapshot(self.cfg.ptr_health_url)[0] if self.cfg.ptr_health_url else None
                text = (status_text if name == 'status' else players_text)(live, ptr, bool(self.cfg.ptr_health_url))
            data = {'content': text, 'allowed_mentions': {'parse': []}}
            if deferred:
                app = self.application_id or d.get('application_id')
                if not SNOWFLAKE.fullmatch(str(app or '')):
                    self.counts['errors'] += 1
                    return name
                self._call('PATCH', f"{API}/webhooks/{app}/{d['token']}/messages/@original", data)
            else:
                self._post(callback, {'type': 4, 'data': data})
            self.counts[name] += 1
            return name

    def _post(self, url, payload):
        self._call('POST', url, payload)

    def _call(self, method, url, payload):
        try:
            status, _ = rest_call(self.rest, method, url, payload=payload)
        except (OSError, urllib.error.URLError) as e:
            self.counts['errors'] += 1
            LOG.warning('answer failed (%s)', type(e).__name__)
            return
        if status >= 300:
            self.counts['errors'] += 1
            LOG.warning('answer refused by Discord (HTTP %d)', status)

    def log_counts(self):
        with self.lock:
            c = dict(self.counts)
            self.counts.clear()
        LOG.info('answered status %d, players %d, records %d; denied %d, limited %d, ignored %d, errors %d',
                 c.get('status', 0), c.get('players', 0), c.get('records', 0), c.get('denied', 0), c.get('limited', 0),
                 c.get('ignored', 0), c.get('errors', 0))


class Worker:
    """Answers interactions off the gateway thread, so a slow health check never delays a heartbeat."""

    def __init__(self, bot, size=50):
        self.bot = bot
        self.queue = queue.Queue(size)
        self.thread = threading.Thread(target=self._loop, name='answers', daemon=True)

    def start(self):
        self.thread.start()

    def submit(self, d):
        try:
            self.queue.put_nowait(d)
        except queue.Full:
            self.bot.counts['dropped'] += 1

    def stop(self):
        if self.thread.is_alive():
            self.queue.put(None)
            self.thread.join(15)

    def _loop(self):
        while True:
            d = self.queue.get()
            if d is None:
                return
            try:
                self.bot.handle(d)
            except Exception as e:  # one bad interaction must not end the bot
                self.bot.counts['errors'] += 1
                LOG.warning('answer failed (%s)', type(e).__name__)


# -- commands --------------------------------------------------------------------------------------------------

def register(cfg, http):
    """Create (or replace) the guild's commands of this application with exactly /status, /players and /records
    (the PUT replaces the whole list)."""
    status, me = rest_call(http, 'GET', f'{API}/applications/@me', token=cfg.token)
    if status != 200 or not isinstance(me, dict) or not SNOWFLAKE.fullmatch(str(me.get('id', ''))):
        raise GatewayError(f'GET /applications/@me answered {status}; check the token')
    # default_member_permissions "0" hides them from everyone but administrators until the owner allows a role in
    # Server Settings > Integrations. A convenience only: the bot's own check (Bot.authorized) is the authority.
    commands = [{'name': n, 'description': text, 'type': 1, 'default_member_permissions': '0'}
                for n, text in COMMANDS.items()]
    status, body = rest_call(http, 'PUT', f"{API}/applications/{me['id']}/guilds/{cfg.guild_id}/commands",
                             token=cfg.token, payload=commands)
    if status != 200:
        raise GatewayError(f'registering the commands answered {status} (is the bot in the guild with the '
                           'applications.commands scope?)')
    print(f'registered {len(commands)} commands in the guild: ' + ', '.join('/' + n for n in COMMANDS))


def check(cfg, http=urllib_http):
    live = fetch_health(http, cfg.health_url)
    ptr = fetch_health(http, cfg.ptr_health_url) if cfg.ptr_health_url else None
    print('/status:\n' + status_text(live, ptr, bool(cfg.ptr_health_url)))
    print('\n/players:\n' + players_text(live, ptr, bool(cfg.ptr_health_url)))
    print('\n/records:\n' + Records(cfg.records_psql, records_connection(cfg), time.monotonic).text())


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--env-file', default=None, help=f'default: $CREDENTIALS_DIRECTORY/{ENV_NAME}, else {DEFAULT_ENV}')
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument('--register', action='store_true', help='create the three slash commands in the guild, then exit')
    mode.add_argument('--check', action='store_true', help='print the answers (health API, /records when configured); no Discord')
    ap.add_argument('--counts-every', type=int, default=3600, help='seconds between count lines in the log')
    ap.add_argument('--verbose', action='store_true', help='also log the Discord user id of each denied attempt')
    args = ap.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format='%(levelname)s %(message)s', stream=sys.stderr)
    try:
        cfg = load_config(args.env_file or default_env_file())
    except ConfigError as e:
        print(f'error: {e}', file=sys.stderr)
        return 2
    redact = TokenFilter([cfg.token])
    for h in logging.getLogger().handlers:
        h.addFilter(redact)
    if args.check:
        check(cfg)
        return 0
    if args.register:
        try:
            register(cfg, urllib_http)
        except GatewayError as e:
            print(f'error: {e}', file=sys.stderr)
            return 2
        return 0

    log_access(cfg)
    bot = Bot(cfg, urllib_http, verbose=args.verbose)
    if cfg.allowed_role_ids or cfg.admin_user_ids:
        bot.guild_owner()
    worker = Worker(bot)
    worker.start()
    gw = Gateway(cfg, urllib_http, worker.submit, on_ready=bot.set_application_id)

    def on_signal(signum, frame):
        gw.stop()
    signal.signal(signal.SIGTERM, on_signal)
    signal.signal(signal.SIGINT, on_signal)

    def counts():
        while not gw._stop.wait(max(args.counts_every, 60)):
            bot.log_counts()
    threading.Thread(target=counts, name='counts', daemon=True).start()
    try:
        gw.run()
    except FatalGateway as e:
        LOG.error('%s', e)
        return 2
    finally:
        worker.stop()
        bot.log_counts()
    return 0


if __name__ == '__main__':
    sys.exit(main())
