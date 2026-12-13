#!/usr/bin/env python3
"""Answer /status, /player-count and /player-details in the Bezgelor Discord. README.md in this folder ("Status bot") is the runbook.

    python3 discord_status_bot.py --register    # once: create the slash commands in the guild
    python3 discord_status_bot.py --check       # print the answers from the health API; no Discord
    python3 discord_status_bot.py               # run: connect to the gateway and answer (the systemd service)

It reads the server's loopback health API (`GET <BEZGELOR_HEALTH_URL>/health`, and the PTR's when
BEZGELOR_PTR_HEALTH_URL is set) and answers with the status, build, uptime, the three listeners and the number of
players in the world. /player-details also reads `<BEZGELOR_HEALTH_URL>/api/v1/players/online` on the same loopback
API and lists the online characters' names: only `character_name`, and only names made of letters; no account,
position or anything else about a player is ever read into a reply. Nothing listens: the bot keeps one outbound websocket to Discord's gateway (intents 0, no privileged intent)
and answers each command with the interaction callback over REST.

Safety: answers only application commands named status, player-count or player-details, from its own application, in the configured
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
    'player-count': 'How many players are online (and on the PTR).',
    'player-details': 'Who is online: the count and the character names (and the PTR\'s).',
}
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
        lines.append(f'Players: {player_count(live)}')
    if ptr_configured:
        lines.append(f'PTR: {NOT_ANSWERING}' if ptr is None
                     else f"PTR: {STATUS_WORDS.get(ptr['status'], 'unknown')}, {player_count(ptr)}")
    return '\n'.join(lines)


def player_count(snap):
    """'12 players online', '1 player online' or 'player count unavailable'."""
    n = snap['players']
    if n is None:
        return 'player count unavailable'
    return f"{n} {'player' if n == 1 else 'players'} online"


def players_line(label, snap):
    if snap is None:
        return f'{label}: {NOT_ANSWERING}'
    return f'{label}: {player_count(snap)}'


# A character name as the game allows it: letters, with single spaces, hyphens or apostrophes between them.
CHARACTER_NAME = re.compile(r"[^\W\d_](?:[^\W\d_]|['\- ](?=[^\W\d_])){0,31}")
NAMES_LIMIT = 1500       # characters of names per realm in one reply (Discord allows 2000 in all)


def fetch_names(http, base_url):
    """The sorted character names of `<base>/api/v1/players/online` (the same loopback API as /health), or None when
    it does not answer with a list. Only `character_name` is read, and only names of letters (CHARACTER_NAME): an
    account id, a position or anything else in a row never reaches a reply."""
    try:
        status, _h, body = http('GET', base_url + '/api/v1/players/online',
                                {'User-Agent': USER_AGENT, 'Accept': 'application/json'}, None, HEALTH_TIMEOUT)
    except (OSError, ValueError, urllib.error.URLError):
        return None
    if status != 200 or len(body) > MAX_HEALTH_BYTES:
        return None
    try:
        rows = json.loads(body).get('players')
    except (ValueError, AttributeError):
        return None
    if not isinstance(rows, list):
        return None
    names = {r.get('character_name') for r in rows if isinstance(r, dict)}
    return sorted((n for n in names if isinstance(n, str) and CHARACTER_NAME.fullmatch(n)), key=str.casefold)


def names_line(snap, names):
    """'Aria, Borin, ...' cut to NAMES_LIMIT characters with '+N more'; '' when nobody is on."""
    if snap is None or not snap['players'] and not names:
        return ''
    if names is None:
        return '(names unavailable)'
    shown, size = [], 0
    for n in names:
        if size + len(n) + 2 > NAMES_LIMIT:
            break
        shown.append(n)
        size += len(n) + 2
    rest = len(names) - len(shown)
    return ', '.join(shown) + (f' +{rest} more' if rest else '')


def players_text(live, ptr, ptr_configured):
    """/player-count: counts only."""
    lines = [players_line('Bezgelor', live)]
    if ptr_configured:
        lines.append(players_line('PTR', ptr))
    return '\n'.join(lines)


def player_details_text(live, ptr, ptr_configured, live_names, ptr_names):
    """/player-details: each count followed by the character names."""
    lines = [players_line('Bezgelor', live), names_line(live, live_names)]
    if ptr_configured:
        lines += [players_line('PTR', ptr), names_line(ptr, ptr_names)]
    return '\n'.join(line for line in lines if line)


class RateLimiter:
    def __init__(self, user_limit, global_limit, clock):
        self.user_limit, self.global_limit, self.clock = user_limit, global_limit, clock
        self.users = {}
        self.all = collections.deque()

    @staticmethod
    def _prune(q, window, now):
        while q and q[0] <= now - window:
            q.popleft()

    def allow(self, user):
        now = self.clock()
        self._prune(self.all, self.global_limit[1], now)
        if len(self.all) >= self.global_limit[0]:
            return False
        if len(self.users) > 10000:
            self.users = {u: q for u, q in self.users.items() if q and q[-1] > now - self.user_limit[1]}
        q = self.users.setdefault(user, collections.deque())
        self._prune(q, self.user_limit[1], now)
        if len(q) >= self.user_limit[0]:
            return False
        q.append(now)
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

    def names(self, base_url):
        """The online character names of one instance (fetch_names), kept CACHE_SECONDS like the report."""
        key = base_url + '#names'
        hit = self.cache.get(key)
        if hit and self.clock() - hit[0] < CACHE_SECONDS:
            return hit[1]
        names = fetch_names(self.health_http, base_url)
        self.cache[key] = (self.clock(), names)
        return names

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
            if not self.limiter.allow(user):                   # denied attempts count too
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
            urls = [self.cfg.health_url] + ([self.cfg.ptr_health_url] if self.cfg.ptr_health_url else [])
            keys = urls + ([u + '#names' for u in urls] if name == 'player-details' else [])
            deferred = not all(self._cached(u) for u in keys)
            if deferred:
                self._post(callback, {'type': 5})
            live, _ = self.snapshot(self.cfg.health_url)
            ptr = self.snapshot(self.cfg.ptr_health_url)[0] if self.cfg.ptr_health_url else None
            ptr_on = bool(self.cfg.ptr_health_url)
            if name == 'status':
                text = status_text(live, ptr, ptr_on)
            elif name == 'player-count':
                text = players_text(live, ptr, ptr_on)
            else:
                text = player_details_text(live, ptr, ptr_on, self.names(self.cfg.health_url),
                                           self.names(self.cfg.ptr_health_url) if ptr_on else None)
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
        LOG.info('answered status %d, player-count %d, player-details %d; denied %d, limited %d, ignored %d, errors %d',
                 c.get('status', 0), c.get('player-count', 0), c.get('player-details', 0), c.get('denied', 0),
                 c.get('limited', 0),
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
    """Create (or replace) the guild's commands of this application with exactly /status, /player-count and /player-details."""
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
    print(f'registered {len(commands)} commands in the guild: ' + ', '.join('/' + c['name'] for c in commands))


def check(cfg, http=urllib_http):
    live = fetch_health(http, cfg.health_url)
    ptr = fetch_health(http, cfg.ptr_health_url) if cfg.ptr_health_url else None
    print('/status:\n' + status_text(live, ptr, bool(cfg.ptr_health_url)))
    print('\n/player-count:\n' + players_text(live, ptr, bool(cfg.ptr_health_url)))
    print('\n/player-details:\n' + player_details_text(
        live, ptr, bool(cfg.ptr_health_url), fetch_names(http, cfg.health_url),
        fetch_names(http, cfg.ptr_health_url) if cfg.ptr_health_url else None))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--env-file', default=None, help=f'default: $CREDENTIALS_DIRECTORY/{ENV_NAME}, else {DEFAULT_ENV}')
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument('--register', action='store_true', help='create the two slash commands in the guild, then exit')
    mode.add_argument('--check', action='store_true', help='print the two answers from the health API; no Discord')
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
