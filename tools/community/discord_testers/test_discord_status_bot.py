"""Unit tests for discord_status_bot.py, the /status, /player-count, /player-details, /records and /datacube bot.

    python3 -m unittest discover -s tools/community/discord_testers -p 'test_*.py'   (from the repository root)

Nothing here reaches Discord or a Bezgelor server. The gateway is a fake websocket server on 127.0.0.1 (`FakeGateway`,
speaking just enough of RFC 6455 and the gateway protocol), Discord's REST API is a fake HTTP layer (`FakeRest`) and the
health API is a small HTTP server on 127.0.0.1 (`FakeHealth`).
"""
import base64
import contextlib
import datetime
import hashlib
import http.server
import importlib.util
import io
import json
import logging
import os
import re
import socket
import stat
import struct
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location('discord_status_bot', os.path.join(HERE, 'discord_status_bot.py'))
sb = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sb)
sb.LOG.addHandler(logging.NullHandler())      # the expected reconnect warnings stay out of the test output

TOKEN = 'FAKE.status-b0t-t0ken.never-printed'
GUILD = '1000'
APP = '3000'
USER = '4000'
CONTRIBUTOR = '1577409860214202460'
OWNER_ID = '4100'
ITOKEN = 'interaction.fake'        # an interaction's token: never logged either
GUID = b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'


# -- fakes ----------------------------------------------------------------------------------------------------

class ServerWS:
    """The server side of one websocket connection, for the fake gateway."""

    def __init__(self, conn):
        self.conn = conn
        self.buf = b''
        self.path = None

    def handshake(self, accept=None):
        while b'\r\n\r\n' not in self.buf:
            data = self.conn.recv(4096)
            if not data:
                raise ConnectionError('closed during handshake')
            self.buf += data
        head, self.buf = self.buf.split(b'\r\n\r\n', 1)
        lines = head.decode().split('\r\n')
        self.path = lines[0].split(' ')[1]
        headers = {k.strip().lower(): v.strip() for k, v in (l.split(':', 1) for l in lines[1:])}
        key = headers['sec-websocket-key'].encode()
        if accept is None:
            accept = base64.b64encode(hashlib.sha1(key + GUID).digest()).decode()
        self.conn.sendall(('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
                           f'Sec-WebSocket-Accept: {accept}\r\n\r\n').encode())
        return headers

    def _read(self, n):
        while len(self.buf) < n:
            data = self.conn.recv(65536)
            if not data:
                raise ConnectionError('closed')
            self.buf += data
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv_frame(self):
        b0, b1 = self._read(2)
        n = b1 & 0x7F
        if n == 126:
            n = struct.unpack('>H', self._read(2))[0]
        elif n == 127:
            n = struct.unpack('>Q', self._read(8))[0]
        if not b1 & 0x80:
            raise AssertionError('a client frame was not masked')
        mask = self._read(4)
        data = bytes(b ^ mask[i % 4] for i, b in enumerate(self._read(n)))
        return b0 & 0x0F, data

    def recv_json(self):
        """The next text message; control frames are recorded in `controls`."""
        while True:
            op, data = self.recv_frame()
            if op == 1:
                return json.loads(data)
            if op == 8:
                raise ConnectionAbortedError(struct.unpack('>H', data[:2])[0] if len(data) >= 2 else 1005)

    def frame(self, op, data, fin=True, masked=False):
        head = bytes([(0x80 if fin else 0) | op])
        n = len(data)
        mbit = 0x80 if masked else 0
        if n < 126:
            head += bytes([mbit | n])
        elif n < 65536:
            head += bytes([mbit | 126]) + struct.pack('>H', n)
        else:
            head += bytes([mbit | 127]) + struct.pack('>Q', n)
        if masked:
            mask = b'\x01\x02\x03\x04'
            data = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
            head += mask
        self.conn.sendall(head + data)

    def send_json(self, obj, fragments=1):
        data = json.dumps(obj).encode()
        if fragments == 1:
            return self.frame(1, data)
        size = len(data) // fragments + 1
        parts = [data[i:i + size] for i in range(0, len(data), size)]
        for i, part in enumerate(parts):
            self.frame(1 if i == 0 else 0, part, fin=(i == len(parts) - 1))

    def close(self, code):
        self.frame(8, struct.pack('>H', code))

    def drain(self, stop, acks=True):
        """Answer heartbeats until the client closes or `stop` is set; returns the close code seen (or None)."""
        self.conn.settimeout(0.1)
        while not stop.is_set():
            try:
                op, data = self.recv_frame()
            except socket.timeout:
                continue
            except (ConnectionError, OSError):
                return None
            if op == 8:
                return struct.unpack('>H', data[:2])[0] if len(data) >= 2 else 1005
            if op == 1 and acks and json.loads(data).get('op') == 1:
                self.send_json({'op': 11})
        return None


class FakeGateway:
    """A loopback websocket server. Each accepted connection runs the next handler, `handler(ws, fake)`."""

    def __init__(self, handlers):
        self.handlers = list(handlers)
        self.paths = []
        self.sent = []          # every gateway message the client sent, per connection
        self.errors = []
        self.stop = threading.Event()
        self.sock = socket.socket()
        self.sock.bind(('127.0.0.1', 0))
        self.sock.listen(5)
        self.sock.settimeout(0.1)
        self.url = f'ws://127.0.0.1:{self.sock.getsockname()[1]}'
        self.thread = threading.Thread(target=self._serve, daemon=True)
        self.thread.start()

    def _serve(self):
        while not self.stop.is_set():
            try:
                conn, _ = self.sock.accept()
            except socket.timeout:
                continue
            conn.settimeout(5)
            ws = ServerWS(conn)
            try:
                ws.handshake()
                self.paths.append(ws.path)
                handler = self.handlers.pop(0) if self.handlers else (lambda ws, fake: ws.drain(fake.stop))
                handler(ws, self)
            except Exception as e:  # recorded, the test asserts there were none
                self.errors.append(repr(e))
            finally:
                with contextlib.suppress(OSError):
                    conn.close()

    def shutdown(self):
        self.stop.set()
        self.thread.join(3)
        self.sock.close()


class FakeRest:
    """Discord's REST API: records every request; `/gateway/bot` answers with the fake gateway's URL."""

    def __init__(self, gateway_url='ws://127.0.0.1:1', status=200, body=None, guild_status=200):
        self.gateway_url = gateway_url
        self.guild_status = guild_status
        self.status = status
        self.body = body
        self.requests = []
        self.event = threading.Event()

    def __call__(self, method, url, headers, body=None, timeout=10):
        self.requests.append((method, url, dict(headers), json.loads(body) if body else None))
        self.event.set()
        if url.endswith('/gateway/bot'):
            return 200, {}, json.dumps({'url': self.gateway_url, 'shards': 1,
                                        'session_start_limit': {'remaining': 999, 'reset_after': 0}}).encode()
        if url.endswith(f'/guilds/{GUILD}') and method == 'GET':
            if self.guild_status != 200:
                return self.guild_status, {}, b'{"message": "Missing Access"}'
            return 200, {}, json.dumps({'id': GUILD, 'name': 'Bezgelor', 'owner_id': OWNER_ID}).encode()
        if url.endswith('/applications/@me'):
            return 200, {}, json.dumps({'id': APP, 'name': 'Discord Helper'}).encode()
        return self.status, {}, (self.body if self.body is not None else b'{}')

    def calls(self, part):
        return [r for r in self.requests if part in r[1]]


def health_report(**over):
    report = {
        'status': 'ok', 'build': '1a2b3c4d5e', 'uptime_seconds': 2 * 86400 + 3 * 3600 + 7 * 60,
        'realm': {'id': 1, 'name': 'Bezgelor', 'instance': 'production'},
        'listeners': {'auth': {'status': 'up', 'port': 6600}, 'realm': {'status': 'up', 'port': 23115},
                      'world': {'status': 'up', 'port': 24000}},
        'database': {'status': 'up', 'latency_ms': 2},
        'zones': {'count': 3, 'players': 12, 'tick_p95_ms': 1.5, 'tick_lag_ms': 0, 'stalled': []},
        'write_behind': {}, 'alerts': [],
    }
    report.update(over)
    return report


class FakeHealth:
    """The loopback health API: serves `report` at /health with `code`; counts requests."""

    def __init__(self, report=None, code=200, raw=None, players=None):
        fake = self
        self.report = report if report is not None else health_report()
        self.code = code
        self.raw = raw
        self.players = players          # rows for /api/v1/players/online; None answers 404
        self.hits = 0
        self.name_hits = 0

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path == '/api/v1/players/online':
                    fake.name_hits += 1
                    ok = fake.players is not None
                    body = json.dumps({'online_count': len(fake.players or []), 'players': fake.players}).encode()
                    self.send_response(200 if ok else 404)
                    self.send_header('Content-Type', 'application/json')
                    self.send_header('Content-Length', str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                fake.hits += 1
                body = fake.raw if fake.raw is not None else json.dumps(fake.report).encode()
                self.send_response(fake.code if self.path == '/health' else 404)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *a):
                pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.url = f'http://127.0.0.1:{self.server.server_address[1]}'
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def shutdown(self):
        self.server.shutdown()
        self.server.server_close()


def closed_port_url():
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
    port = s.getsockname()[1]
    s.close()
    return f'http://127.0.0.1:{port}'


def config(**over):
    values = dict(token=TOKEN, guild_id=GUILD, health_url='http://127.0.0.1:1', ptr_health_url=None,
                  allowed_role_ids=frozenset({CONTRIBUTOR}), admin_user_ids=frozenset())
    values.update(over)
    return sb.Config(**values)


def member(uid, roles=None, username='some-player'):
    """A guild member as INTERACTION_CREATE carries it; by default holding the Contributor role."""
    return {'user': {'id': uid, 'username': username}, 'roles': [CONTRIBUTOR] if roles is None else roles}


def private(callback_body):
    """Whether the answer is ephemeral: set on the callback, whether it answers at once (4) or defers (5)."""
    return bool((callback_body.get('data') or {}).get('flags', 0) & 64)


def press(cid, uid=USER, roles=None, component_type=2):
    """A press of a message component (interaction type 3), as Discord sends it."""
    return {'id': '5001', 'application_id': APP, 'type': 3, 'token': ITOKEN, 'guild_id': GUILD,
            'channel_id': '6000', 'member': member(uid, roles), 'message': {'id': '5002', 'flags': 64},
            'data': {'custom_id': cid, 'component_type': component_type}}


def public_option(value=True):
    return {'options': [{'name': 'public', 'type': 5, 'value': value}]}


def interaction(name='status', **over):
    d = {'id': '5000', 'application_id': APP, 'type': 2, 'token': ITOKEN, 'guild_id': GUILD,
         'channel_id': '6000', 'member': member(USER),
         'data': {'id': '7000', 'name': name, 'type': 1}}
    d.update(over)
    return d


class Clock:
    def __init__(self):
        self.t = 1000.0

    def __call__(self):
        return self.t


def fast_gateway(rest, on_interaction, **kw):
    return sb.Gateway(config(), rest, on_interaction, allow_insecure_loopback=True, backoff_base=0.01,
                      invalid_session_wait=(0.01, 0.02), **kw)


def run_in_thread(gw):
    result = {}

    def target():
        try:
            gw.run()
            result['ok'] = True
        except Exception as e:
            result['error'] = e

    t = threading.Thread(target=target, daemon=True)
    t.start()
    return t, result


def wait_for(cond, timeout=5.0):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if cond():
            return True
        time.sleep(0.01)
    return False


def hello(ws, interval=100):
    ws.send_json({'op': 10, 'd': {'heartbeat_interval': interval}})


def ready(ws, fake, seq=1, session='sess-1', resume_path='/resume'):
    ws.send_json({'op': 0, 't': 'READY', 's': seq, 'd': {
        'v': 10, 'session_id': session, 'resume_gateway_url': fake.url + resume_path,
        'application': {'id': APP, 'flags': 0}, 'user': {'id': '9', 'username': 'Discord Helper'}, 'guilds': []}})


# -- the websocket client ---------------------------------------------------------------------------------------

class WebSocketTest(unittest.TestCase):
    def serve_once(self, handler):
        fake = FakeGateway([handler])
        self.addCleanup(fake.shutdown)
        return fake

    def test_handshake_masked_text_round_trip_and_64_bit_lengths(self):
        got = {}

        def handler(ws, fake):
            op, data = ws.recv_frame()
            got['first'] = (op, data)
            ws.frame(1, b'x' * 70000)
            ws.drain(fake.stop)

        fake = self.serve_once(handler)
        ws = sb.WebSocket.connect(fake.url + '/?v=10&encoding=json', allow_insecure_loopback=True)
        ws.send_text('{"hello": 1}')
        self.assertEqual(ws.recv(2), 'x' * 70000)
        ws.close(1000)
        self.assertEqual(got['first'], (1, b'{"hello": 1}'))
        self.assertEqual(fake.paths, ['/?v=10&encoding=json'])
        self.assertEqual(fake.errors, [])

    def test_fragmented_message_with_a_ping_in_between_and_pong(self):
        pongs = []

        def handler(ws, fake):
            ws.frame(1, b'{"a":', fin=False)
            ws.frame(9, b'are-you-there')
            ws.frame(0, b' 1', fin=False)
            ws.frame(0, b'}', fin=True)
            op, data = ws.recv_frame()
            pongs.append((op, data))
            ws.drain(fake.stop)

        fake = self.serve_once(handler)
        ws = sb.WebSocket.connect(fake.url + '/', allow_insecure_loopback=True)
        self.addCleanup(ws.sock.close)
        self.assertEqual(ws.recv(2), '{"a": 1}')
        self.assertTrue(wait_for(lambda: pongs))
        self.assertEqual(pongs, [(10, b'are-you-there')])
        ws.close(1000)

    def test_close_from_the_server_is_raised_with_its_code(self):
        def handler(ws, fake):
            ws.close(4004)
            ws.drain(fake.stop)

        fake = self.serve_once(handler)
        ws = sb.WebSocket.connect(fake.url + '/', allow_insecure_loopback=True)
        self.addCleanup(ws.sock.close)
        with self.assertRaises(sb.WsClosed) as cm:
            ws.recv(2)
        self.assertEqual(cm.exception.code, 4004)

    def test_a_masked_server_frame_is_a_protocol_error(self):
        def handler(ws, fake):
            ws.frame(1, b'{}', masked=True)
            ws.drain(fake.stop)

        fake = self.serve_once(handler)
        ws = sb.WebSocket.connect(fake.url + '/', allow_insecure_loopback=True)
        self.addCleanup(ws.sock.close)
        with self.assertRaises(sb.WsProtocolError):
            ws.recv(2)

    def test_recv_times_out_without_losing_a_partial_frame(self):
        def handler(ws, fake):
            data = b'{"late": true}'
            ws.conn.sendall(bytes([0x81, len(data)]) + data[:4])
            time.sleep(0.3)
            ws.conn.sendall(data[4:])
            ws.drain(fake.stop)

        fake = self.serve_once(handler)
        ws = sb.WebSocket.connect(fake.url + '/', allow_insecure_loopback=True)
        self.addCleanup(ws.sock.close)
        with self.assertRaises(sb.WsTimeout):
            ws.recv(0.1)
        self.assertEqual(ws.recv(2), '{"late": true}')

    def test_a_wrong_accept_header_is_refused(self):
        srv = socket.socket()
        srv.bind(('127.0.0.1', 0))
        srv.listen(1)
        self.addCleanup(srv.close)

        def serve():
            conn, _ = srv.accept()
            ServerWS(conn).handshake(accept='bm90IHRoZSByaWdodCBvbmU=')
            time.sleep(0.2)
            conn.close()
        threading.Thread(target=serve, daemon=True).start()
        with self.assertRaises(sb.WsProtocolError):
            sb.WebSocket.connect(f'ws://127.0.0.1:{srv.getsockname()[1]}/', allow_insecure_loopback=True)

    def test_plain_ws_is_refused_off_loopback_and_by_default(self):
        with self.assertRaises(sb.WsProtocolError):
            sb.WebSocket.connect('ws://gateway.discord.gg/', allow_insecure_loopback=True)
        with self.assertRaises(sb.WsProtocolError):
            sb.WebSocket.connect('ws://127.0.0.1:1/')


# -- the gateway protocol -----------------------------------------------------------------------------------------

class GatewayTest(unittest.TestCase):
    def start(self, handlers, **kw):
        fake = FakeGateway(handlers)
        self.addCleanup(fake.shutdown)
        rest = FakeRest(fake.url)
        received = []
        gw = fast_gateway(rest, received.append, **kw)
        thread, result = run_in_thread(gw)

        def stop():
            gw.stop()
            thread.join(3)
        self.addCleanup(stop)
        return fake, rest, gw, received, thread, result

    def test_identify_without_privileged_intents_heartbeat_ack_ready_and_an_interaction(self):
        sent = {}

        def handler(ws, fake):
            hello(ws, interval=150)
            sent['identify'] = ws.recv_json()
            ready(ws, fake)
            sent['heartbeat'] = ws.recv_json()
            ws.send_json({'op': 11})
            ws.frame(9, b'p')                                   # a ping: answered with a pong, not a message
            ws.send_json({'op': 0, 't': 'INTERACTION_CREATE', 's': 2, 'd': interaction()}, fragments=3)
            ws.drain(fake.stop)

        fake, rest, gw, received, thread, result = self.start([handler])
        self.assertTrue(wait_for(lambda: received))
        ident = sent['identify']
        self.assertEqual(ident['op'], 2)
        self.assertEqual(ident['d']['intents'], 0)
        self.assertEqual(ident['d']['token'], TOKEN)
        self.assertNotIn('presence', ident['d'])
        self.assertEqual(sent['heartbeat']['op'], 1)
        self.assertEqual(received, [interaction()])
        self.assertEqual(gw.session_id, 'sess-1')
        self.assertEqual(gw.application_id, APP)
        self.assertEqual(gw.seq, 2)
        self.assertEqual(rest.calls('/gateway/bot')[0][0], 'GET')
        self.assertTrue(fake.paths[0].startswith('/?v=10&encoding=json'))
        self.assertEqual(fake.errors, [])

    def test_op7_reconnect_resumes_at_the_resume_url_with_the_last_sequence(self):
        sent = {}

        def first(ws, fake):
            hello(ws)
            ws.recv_json()
            ready(ws, fake, seq=5)
            ws.send_json({'op': 7, 'd': None})
            sent['close'] = ws.drain(fake.stop)

        def second(ws, fake):
            hello(ws)
            sent['resume'] = ws.recv_json()
            ws.send_json({'op': 0, 't': 'RESUMED', 's': 6, 'd': {}})
            ws.drain(fake.stop)

        fake, rest, gw, received, thread, result = self.start([first, second])
        self.assertTrue(wait_for(lambda: 'resume' in sent))
        self.assertEqual(sent['resume'], {'op': 6, 'd': {'token': TOKEN, 'session_id': 'sess-1', 'seq': 5}})
        self.assertTrue(fake.paths[1].startswith('/resume?v=10&encoding=json'))
        self.assertNotIn(sent.get('close'), (1000, 1001))          # 1000/1001 would end the session
        self.assertEqual(len(rest.calls('/gateway/bot')), 1)

    def test_heartbeat_without_ack_closes_the_zombie_and_resumes(self):
        sent = {}

        def first(ws, fake):
            hello(ws, interval=80)
            ws.recv_json()
            ready(ws, fake, seq=3)
            sent['close'] = ws.drain(fake.stop, acks=False)       # never acknowledges

        def second(ws, fake):
            hello(ws)
            sent['resume'] = ws.recv_json()
            ws.drain(fake.stop)

        fake, rest, gw, received, thread, result = self.start([first, second])
        self.assertTrue(wait_for(lambda: 'resume' in sent))
        self.assertEqual(sent['resume']['op'], 6)
        self.assertEqual(sent['resume']['d']['seq'], 3)
        self.assertIsNotNone(sent['close'])
        self.assertNotIn(sent['close'], (1000, 1001))

    def test_invalid_session_not_resumable_identifies_again(self):
        sent = {}

        def first(ws, fake):
            hello(ws)
            ws.recv_json()
            ready(ws, fake)
            ws.send_json({'op': 9, 'd': False})
            ws.drain(fake.stop)

        def second(ws, fake):
            hello(ws)
            sent['next'] = ws.recv_json()
            ws.drain(fake.stop)

        fake, rest, gw, received, thread, result = self.start([first, second])
        self.assertTrue(wait_for(lambda: 'next' in sent))
        self.assertEqual(sent['next']['op'], 2)
        self.assertEqual(sent['next']['d']['intents'], 0)

    def test_invalid_session_resumable_resumes(self):
        sent = {}

        def first(ws, fake):
            hello(ws)
            ws.recv_json()
            ready(ws, fake, seq=4)
            ws.send_json({'op': 9, 'd': True})
            ws.drain(fake.stop)

        def second(ws, fake):
            hello(ws)
            sent['next'] = ws.recv_json()
            ws.drain(fake.stop)

        fake, rest, gw, received, thread, result = self.start([first, second])
        self.assertTrue(wait_for(lambda: 'next' in sent))
        self.assertEqual(sent['next']['op'], 6)

    def test_server_requested_heartbeat_is_sent_at_once(self):
        sent = {}

        def handler(ws, fake):
            hello(ws, interval=60000)
            ws.recv_json()
            ready(ws, fake, seq=8)
            ws.send_json({'op': 1, 'd': None})
            sent['hb'] = ws.recv_json()
            ws.drain(fake.stop)

        self.start([handler])
        self.assertTrue(wait_for(lambda: 'hb' in sent))
        self.assertEqual(sent['hb'], {'op': 1, 'd': 8})

    def test_authentication_failed_is_fatal_and_does_not_reconnect(self):
        def handler(ws, fake):
            hello(ws)
            ws.recv_json()
            ws.close(4004)
            ws.drain(fake.stop)

        fake, rest, gw, received, thread, result = self.start([handler])
        thread.join(5)
        self.assertFalse(thread.is_alive())
        self.assertIsInstance(result.get('error'), sb.FatalGateway)
        self.assertEqual(result['error'].code, 4004)
        self.assertEqual(len(fake.paths), 1)

    def test_session_timed_out_close_drops_the_session(self):
        sent = {}

        def first(ws, fake):
            hello(ws)
            ws.recv_json()
            ready(ws, fake)
            ws.close(4009)
            ws.drain(fake.stop)

        def second(ws, fake):
            hello(ws)
            sent['next'] = ws.recv_json()
            ws.drain(fake.stop)

        self.start([first, second])
        self.assertTrue(wait_for(lambda: 'next' in sent))
        self.assertEqual(sent['next']['op'], 2)

    def test_a_lost_connection_reconnects_with_backoff(self):
        sent = {}

        def first(ws, fake):
            hello(ws)
            ws.recv_json()
            ready(ws, fake, seq=2)
            ws.conn.close()                                       # no close frame: a dropped connection

        def second(ws, fake):
            hello(ws)
            sent['next'] = ws.recv_json()
            ws.drain(fake.stop)

        self.start([first, second])
        self.assertTrue(wait_for(lambda: 'next' in sent))
        self.assertEqual(sent['next']['op'], 6)

    def test_a_gateway_url_off_discord_is_refused(self):
        rest = FakeRest('wss://evil.example.com')
        gw = sb.Gateway(config(), rest, lambda d: None)
        with self.assertRaises(sb.GatewayError):
            gw.gateway_url()


# -- answering ------------------------------------------------------------------------------------------------

class BotTest(unittest.TestCase):
    def health(self, **kw):
        h = FakeHealth(**kw)
        self.addCleanup(h.shutdown)
        return h

    def bot(self, health_url, ptr_url=None, rest=None, clock=None, **kw):
        rest = rest or FakeRest()
        b = sb.Bot(config(health_url=health_url, ptr_health_url=ptr_url, **kw), rest, clock=clock or Clock())
        b.application_id = APP
        return b, rest

    def answer(self, rest):
        """The content the user sees: the callback's (type 4) or the edit's after a deferral (type 5)."""
        cb = rest.calls('/callback')
        self.assertEqual(len(cb), 1)
        method, url, headers, body = cb[0]
        self.assertEqual(method, 'POST')
        self.assertNotIn('Authorization', headers)
        if body['type'] == 5:
            edit = rest.calls('/messages/@original')
            self.assertEqual(len(edit), 1)
            self.assertEqual(edit[0][0], 'PATCH')
            data = edit[0][3]
        else:
            self.assertEqual(body['type'], 4)
            data = body['data']
        self.assertEqual(data['allowed_mentions'], {'parse': []})
        return body, data

    def test_status_up(self):
        h = self.health()
        b, rest = self.bot(h.url)
        b.handle(interaction('status'))
        body, data = self.answer(rest)
        text = data['content']
        self.assertIn('online', text)
        self.assertIn('1a2b3c4d5e', text)
        self.assertIn('2 d 3 h 7 min', text)
        self.assertIn('auth up', text)
        self.assertIn('realm up', text)
        self.assertIn('world up', text)
        self.assertIn('Players: 12 players online', text)
        self.assertTrue(private(body))                              # private unless asked to post
        self.assertEqual(data['components'], sb.share_button('share:status'))
        self.assertEqual(rest.calls('/callback')[0][1], f'{sb.API}/interactions/5000/{ITOKEN}/callback')

    def test_status_shows_the_ptr_player_count_and_an_unknown_count(self):
        ptr_report = health_report()
        ptr_report['zones']['players'] = 1
        live_report = health_report()
        del live_report['zones']['players']
        live, ptr = self.health(report=live_report), self.health(report=ptr_report)
        b, rest = self.bot(live.url, ptr.url)
        b.handle(interaction('status'))
        text = self.answer(rest)[1]['content']
        self.assertIn('Players: player count unavailable', text)
        self.assertIn('PTR: online (ok), 1 player online', text)

    def rows(self, *names):
        return [{'account_id': 900 + i, 'character_name': n, 'entity_guid': 7000 + i} for i, n in enumerate(names)]

    def test_player_details_lists_the_names_sorted(self):
        h = self.health(players=self.rows('Zed Vane', 'aria Moon', "O'Brien Hale", 'Mira-Lee Dusk'))
        b, rest = self.bot(h.url)
        b.handle(interaction('player-details'))
        text = self.answer(rest)[1]['content']
        self.assertEqual(text, "Bezgelor: 12 players online\naria Moon, Mira-Lee Dusk, O'Brien Hale, Zed Vane")
        self.assertNotIn('900', text)                                        # no account id
        self.assertNotIn('7000', text)

    def test_player_details_drops_names_that_are_not_plain_letters(self):
        bad = ['@everyone', '<@4000>', 'Zorg123', 'x' * 40, 'two  spaces', '**bold**', 'a\nb', '', None, 5,
               'trailing-', ' Lead']
        h = self.health(players=self.rows('Good Name', *bad) + [{'account_id': 1}, 'junk'])
        b, rest = self.bot(h.url)
        b.handle(interaction('player-details'))
        data = self.answer(rest)[1]
        self.assertEqual(data['content'], 'Bezgelor: 12 players online\nGood Name')
        self.assertEqual(data['allowed_mentions'], {'parse': []})

    def test_player_details_without_the_names_endpoint_shows_the_count(self):
        h = self.health()                                                   # answers 404 for the names
        b, rest = self.bot(h.url)
        b.handle(interaction('player-details'))
        self.assertEqual(self.answer(rest)[1]['content'], 'Bezgelor: 12 players online\n(names unavailable)')

    def test_player_details_with_nobody_online_has_no_names_line(self):
        report = health_report()
        report['zones']['players'] = 0
        h = self.health(report=report, players=[])
        b, rest = self.bot(h.url)
        b.handle(interaction('player-details'))
        self.assertEqual(self.answer(rest)[1]['content'], 'Bezgelor: 0 players online')

    def test_player_details_for_the_ptr_too(self):
        live = self.health(players=self.rows('Live One'))
        ptr_report = health_report()
        ptr_report['zones']['players'] = 1
        ptr = self.health(report=ptr_report, players=self.rows('Ptr Tester'))
        b, rest = self.bot(live.url, ptr.url)
        b.handle(interaction('player-details'))
        self.assertEqual(self.answer(rest)[1]['content'],
                         'Bezgelor: 12 players online\nLive One\nPTR: 1 player online\nPtr Tester')

    def test_a_long_list_is_cut_with_a_count_of_the_rest(self):
        names = [f'Name{chr(97 + i % 26)}{chr(97 + i // 26)} Long Surname' for i in range(400)]
        h = self.health(players=self.rows(*names))
        b, rest = self.bot(h.url)
        b.handle(interaction('player-details'))
        text = self.answer(rest)[1]['content']
        self.assertLess(len(text), 2000)
        self.assertRegex(text, r' \+\d+ more$')

    def test_player_count_never_reads_the_names(self):
        h = self.health(players=self.rows('Secret Person'))
        b, rest = self.bot(h.url)
        b.handle(interaction('player-count'))
        self.assertEqual(self.answer(rest)[1]['content'], 'Bezgelor: 12 players online')
        self.assertEqual(h.name_hits, 0)
        b.handle(interaction('status'))
        self.assertEqual(h.name_hits, 0)

    def test_names_are_kept_ten_seconds(self):
        h = self.health(players=self.rows('Live One'))
        clock = Clock()
        b, rest = self.bot(h.url, clock=clock)
        b.handle(interaction('player-details'))
        b.handle(interaction('player-details', member=member('4001')))
        self.assertEqual(h.name_hits, 1)
        clock.t += sb.CACHE_SECONDS + 1
        b.handle(interaction('player-details', member=member('4002')))
        self.assertEqual(h.name_hits, 2)

    def test_status_when_the_health_endpoint_does_not_answer(self):
        b, rest = self.bot(closed_port_url())
        b.handle(interaction('status'))
        body, data = self.answer(rest)
        self.assertIn('the server is not answering', data['content'])

    def test_status_down_report(self):
        report = health_report(status='down')
        report['listeners']['world'] = {'status': 'down', 'port': None}
        h = self.health(report=report, code=503)
        b, rest = self.bot(h.url)
        b.handle(interaction('status'))
        body, data = self.answer(rest)
        self.assertIn('down', data['content'])
        self.assertIn('world down', data['content'])

    def test_status_garbage_is_not_answering(self):
        h = self.health(raw=b'<html>bad gateway</html>', code=502)
        b, rest = self.bot(h.url)
        b.handle(interaction('status'))
        self.assertIn('the server is not answering', self.answer(rest)[1]['content'])

    def test_players_live_and_ptr_counts(self):
        live = self.health()
        ptr_report = health_report()
        ptr_report['zones']['players'] = 3
        ptr = self.health(report=ptr_report)
        b, rest = self.bot(live.url, ptr.url)
        b.handle(interaction('player-count'))
        text = self.answer(rest)[1]['content']
        self.assertIn('12', text)
        self.assertIn('PTR', text)
        self.assertIn('3', text)

    def test_players_with_the_ptr_down(self):
        live = self.health()
        b, rest = self.bot(live.url, closed_port_url())
        b.handle(interaction('player-count'))
        text = self.answer(rest)[1]['content']
        self.assertIn('12', text)
        self.assertIn('PTR: the server is not answering', text)

    def test_the_health_report_is_cached_for_10_seconds(self):
        h = self.health()
        clock = Clock()
        b, rest = self.bot(h.url, clock=clock)
        b.handle(interaction('status'))
        self.assertEqual(rest.calls('/callback')[0][3]['type'], 5)  # not cached: deferred, then edited
        clock.t += 9
        rest2 = FakeRest()
        b.rest = rest2
        b.handle(interaction('player-count', member=member('4001')))
        self.assertEqual(h.hits, 1)
        self.assertEqual(rest2.calls('/callback')[0][3]['type'], 4)  # cached: answered at once
        clock.t += 2
        b.rest = FakeRest()
        b.handle(interaction('status', member=member('4002')))
        self.assertEqual(h.hits, 2)

    def test_ignores_everything_but_its_two_commands_in_its_guild(self):
        h = self.health()
        b, rest = self.bot(h.url)
        for d in (
            interaction('status', guild_id='9999'),                              # another guild
            {k: v for k, v in interaction('status').items() if k != 'guild_id'},  # a DM
            interaction('status', type=1),                                       # ping
            interaction('status', type=3),                                       # a button
            interaction('status', type=4),                                       # autocomplete
            interaction('status', type=5),                                       # a modal
            interaction('kick'),                                                 # not ours
            interaction('status', data={'name': 'status', 'type': 2}),           # a user context menu
            interaction('status', application_id='1'),                           # another application
            interaction('status', token='../../evil'),                           # not a token
            interaction('status', id='12/../x'),
        ):
            self.assertIsNone(b.handle(d))
        self.assertEqual(rest.requests, [])
        self.assertEqual(h.hits, 0)

    def test_per_user_rate_limit(self):
        h = self.health()
        clock = Clock()
        b, rest = self.bot(h.url, clock=clock, user_limit=(2, 30), global_limit=(100, 60))
        for _ in range(3):
            b.rest = FakeRest()
            b.handle(interaction('status'))
        body = b.rest.calls('/callback')[0][3]
        self.assertEqual(body['type'], 4)
        self.assertTrue(body['data']['flags'] & 64)
        self.assertIn('Too many', body['data']['content'])
        b.rest = FakeRest()
        b.handle(interaction('status', member=member('4009')))   # someone else is answered
        self.assertNotIn('Too many', self.answer(b.rest)[1]['content'])
        clock.t += 31
        b.rest = FakeRest()
        b.handle(interaction('status'))
        self.assertNotIn('Too many', self.answer(b.rest)[1]['content'])

    def test_global_rate_limit(self):
        h = self.health()
        b, rest = self.bot(h.url, user_limit=(100, 30), global_limit=(3, 60))
        for i in range(4):
            b.rest = FakeRest()
            b.handle(interaction('status', member=member(str(5000 + i))))
        self.assertIn('Too many', b.rest.calls('/callback')[0][3]['data']['content'])

    def test_no_player_data_and_no_user_input_reaches_a_reply(self):
        planted = ['SECRETNAME', 'acct-777', 'char-Zorg', '1234.5', 'pos-x', '@everyone', '<@4000>',
                   'some-player', 'INJECTED', 'db.internal', 'drop table']
        report = health_report(build='<@&1> @everyone INJECTED', status='degraded SECRETNAME')
        report['players'] = [{'account_id': 'acct-777', 'character_name': 'char-Zorg', 'position': [1234.5, 0, 0]}]
        report['zones']['players'] = 7
        report['zones']['stalled'] = ['pos-x SECRETNAME']
        report['alerts'] = [{'rule': 'x', 'severity': 'warn', 'message': 'SECRETNAME lagging'}]
        report['database'] = {'status': 'down', 'error': 'db.internal refused SECRETNAME'}
        report['realm'] = {'id': 1, 'name': 'SECRETNAME', 'instance': 'production'}
        report['listeners']['auth'] = {'status': 'up SECRETNAME', 'port': 6600}
        report['uptime_seconds'] = 'drop table'
        h = self.health(report=report)
        ptr = self.health(report=report)
        user_input = interaction('player-count', member=member(USER),
                                 data={'name': 'player-count', 'type': 1,
                                       'options': [{'name': 'who', 'type': 3, 'value': 'INJECTED <@4000>'}]})
        for name in ('status', 'player-count', 'player-details'):
            b, rest = self.bot(h.url, ptr.url)
            d = dict(user_input)
            d['data'] = dict(user_input['data'], name=name)
            b.handle(d)
            body, data = self.answer(rest)
            dumped = json.dumps([r[3] for r in rest.requests])
            for p in planted:
                self.assertNotIn(p, dumped, f'{p!r} reached the /{name} reply')
            self.assertEqual(set(data) - {'content', 'allowed_mentions', 'flags', 'components'}, set())
        self.assertIn('7', data['content'])

    def test_an_end_to_end_answer_through_the_worker(self):
        h = self.health()
        rest = FakeRest()
        b, _ = self.bot(h.url, rest=rest)
        worker = sb.Worker(b)
        worker.start()
        self.addCleanup(worker.stop)
        worker.submit(interaction('player-count'))
        self.assertTrue(wait_for(lambda: rest.calls('/messages/@original') or
                                 [c for c in rest.calls('/callback') if c[3]['type'] == 4]))


# -- who may ask ----------------------------------------------------------------------------------------------------

DENIED = 'You do not have access to this command.'


class AccessTest(unittest.TestCase):
    """The bot itself decides who is answered; Discord's command permissions are only a convenience."""

    def setUp(self):
        self.h = FakeHealth()
        self.addCleanup(self.h.shutdown)

    def bot(self, rest=None, verbose=False, **cfg):
        rest = rest or FakeRest()
        b = sb.Bot(config(health_url=self.h.url, **cfg), rest, clock=Clock(), verbose=verbose)
        b.application_id = APP
        return b, rest

    def assert_answered(self, rest):
        cb = rest.calls('/callback')
        self.assertEqual(len(cb), 1)
        if cb[0][3]['type'] == 5:
            content = rest.calls('/messages/@original')[0][3]['content']
        else:
            content = cb[0][3]['data']['content']
        self.assertIn('Bezgelor:', content)
        self.assertNotIn(DENIED, content)

    def assert_denied(self, rest):
        cb = rest.calls('/callback')
        self.assertEqual(len(cb), 1)
        body = cb[0][3]
        self.assertEqual(body['type'], 4)
        self.assertEqual(body['data'], {'content': DENIED, 'flags': 64, 'allowed_mentions': {'parse': []}})
        self.assertEqual(rest.calls('/messages/@original'), [])
        self.assertEqual(self.h.hits, 0)                               # nothing about the server was even read

    def test_allowed_by_role(self):
        b, rest = self.bot()
        self.assertEqual(b.handle(interaction('status', member=member('4200', roles=['1', CONTRIBUTOR]))), 'status')
        self.assert_answered(rest)
        self.assertEqual(rest.calls('/guilds/'), [])                   # a role match needs no owner lookup

    def test_allowed_by_admin_user_id(self):
        b, rest = self.bot(admin_user_ids=frozenset({'4300'}))
        b.handle(interaction('player-count', member=member('4300', roles=[])))
        self.assert_answered(rest)

    def test_allowed_as_the_guild_owner_with_the_owner_fetched_once(self):
        b, rest = self.bot()
        b.handle(interaction('status', member=member(OWNER_ID, roles=[])))
        self.assert_answered(rest)
        b.rest = FakeRest()
        b.handle(interaction('player-count', member=member(OWNER_ID, roles=[])))
        self.assert_answered(b.rest)
        self.assertEqual(len(rest.calls(f'/guilds/{GUILD}')) + len(b.rest.calls(f'/guilds/{GUILD}')), 1)
        method, url, headers, body = rest.calls(f'/guilds/{GUILD}')[0]
        self.assertEqual((method, url), ('GET', f'{sb.API}/guilds/{GUILD}'))
        self.assertEqual(headers['Authorization'], f'Bot {TOKEN}')

    def test_denied_without_the_role(self):
        b, rest = self.bot()
        self.assertEqual(b.handle(interaction('status', member=member('4400', roles=['999']))), 'denied')
        self.assert_denied(rest)

    def test_denied_when_the_roles_field_is_missing_or_not_a_list(self):
        for m in ({'user': {'id': '4401'}}, {'user': {'id': '4402'}, 'roles': CONTRIBUTOR},
                  {'user': {'id': '4403'}, 'roles': [int(CONTRIBUTOR)]}):
            b, rest = self.bot()
            b.handle(interaction('status', member=m))
            self.assert_denied(rest)

    def test_denied_in_direct_messages(self):
        b, rest = self.bot(admin_user_ids=frozenset({USER}))
        dm = {k: v for k, v in interaction('status').items() if k not in ('guild_id', 'member')}
        dm['user'] = {'id': USER}
        self.assertIsNone(b.handle(dm))
        self.assertEqual(rest.requests, [])
        self.assertEqual(self.h.hits, 0)

    def test_fail_closed_with_nothing_configured_even_for_the_owner(self):
        b, rest = self.bot(allowed_role_ids=frozenset(), admin_user_ids=frozenset())
        b.handle(interaction('status', member=member(OWNER_ID, roles=[CONTRIBUTOR])))
        self.assert_denied(rest)
        self.assertEqual(rest.calls('/guilds/'), [])

    def test_fail_closed_when_the_owner_lookup_fails(self):
        b, rest = self.bot(rest=FakeRest(guild_status=403))
        b.handle(interaction('status', member=member(OWNER_ID, roles=[])))
        self.assert_denied(rest)
        b.rest = FakeRest(guild_status=403)
        b.handle(interaction('status', member=member('4500', roles=[CONTRIBUTOR])))   # the lists still work
        self.assert_answered(b.rest)

    def test_the_denied_reply_reveals_nothing_and_echoes_nothing(self):
        b, rest = self.bot()
        d = interaction('player-count', member=member('4600', roles=[], username='INJECTED-NAME'))
        d['data'] = dict(d['data'], options=[{'name': 'x', 'type': 3, 'value': 'INJECTED <@4000>'}])
        b.handle(d)
        self.assert_denied(rest)
        dumped = json.dumps([r[3] for r in rest.requests])
        for p in ('INJECTED', '<@4000>', '12', 'online', 'Build', '1a2b3c4d5e', '4600'):
            self.assertNotIn(p, dumped)

    def test_denied_attempts_count_against_the_rate_limit(self):
        b, rest = self.bot(user_limit=(2, 60))
        for _ in range(2):
            b.rest = FakeRest()
            b.handle(interaction('status', member=member('4700', roles=[])))
        b.rest = FakeRest()
        self.assertEqual(b.handle(interaction('status', member=member('4700', roles=[CONTRIBUTOR]))), 'limited')

    def test_denials_are_logged_as_counts_and_ids_only_when_verbose(self):
        for verbose in (False, True):
            stream = io.StringIO()
            handler = logging.StreamHandler(stream)
            sb.LOG.addHandler(handler)
            old = sb.LOG.level
            sb.LOG.setLevel(logging.DEBUG)
            try:
                b, rest = self.bot(verbose=verbose)
                b.handle(interaction('status', member=member('4800', roles=[], username='some-name')))
                b.log_counts()
            finally:
                sb.LOG.removeHandler(handler)
                sb.LOG.setLevel(old)
            text = stream.getvalue()
            self.assertIn('denied 1', text)
            self.assertNotIn('some-name', text)
            self.assertNotIn(TOKEN, text)
            if verbose:
                self.assertIn('4800', text)
            else:
                self.assertNotIn('4800', text)

    def test_startup_says_when_nobody_can_be_answered(self):
        stream = io.StringIO()
        handler = logging.StreamHandler(stream)
        sb.LOG.addHandler(handler)
        old = sb.LOG.level
        sb.LOG.setLevel(logging.INFO)
        self.addCleanup(lambda: (sb.LOG.removeHandler(handler), sb.LOG.setLevel(old)))
        sb.log_access(config(allowed_role_ids=frozenset(), admin_user_ids=frozenset()))
        self.assertIn('answers nobody', stream.getvalue())
        stream.seek(0)
        stream.truncate(0)
        sb.log_access(config())
        self.assertIn('1 role', stream.getvalue())
        self.assertNotIn(CONTRIBUTOR, stream.getvalue())
        self.assertNotIn(TOKEN, stream.getvalue())


# -- configuration, registration, logs ----------------------------------------------------------------------------

class ShareTest(unittest.TestCase):
    """Answers are private by default; `public:True` or the "Post in channel" button posts them for everyone."""

    def setUp(self):
        self.h = FakeHealth(players=[])
        self.addCleanup(self.h.shutdown)

    def bot(self, **cfg):
        rest = FakeRest()
        b = sb.Bot(config(health_url=self.h.url, **cfg), rest, clock=Clock())
        b.application_id = APP
        return b, rest

    def answer(self, rest):
        """(private?, the message data) of the one answer."""
        cb = rest.calls('/callback')
        self.assertEqual(len(cb), 1)
        body = cb[0][3]
        data = rest.calls('/messages/@original')[-1][3] if body['type'] == 5 else body['data']
        self.assertEqual(data['allowed_mentions'], {'parse': []})
        return private(body), data

    def test_every_command_is_private_by_default_with_a_post_button(self):
        for name in ('status', 'player-count', 'player-details'):
            b, rest = self.bot()
            self.assertEqual(b.handle(interaction(name)), name)
            hidden, data = self.answer(rest)
            self.assertTrue(hidden, name)
            self.assertEqual(data['components'], sb.share_button(f'share:{name}'))

    def test_the_public_flag_posts_for_everyone_without_a_button(self):
        for name in ('status', 'player-count', 'player-details'):
            b, rest = self.bot()
            d = interaction(name)
            d['data'] = dict(d['data'], **public_option())
            self.assertEqual(b.handle(d), name)
            hidden, data = self.answer(rest)
            self.assertFalse(hidden, name)
            self.assertNotIn('components', data)

    def test_public_false_is_the_same_as_leaving_it_out(self):
        b, rest = self.bot()
        d = interaction('status')
        d['data'] = dict(d['data'], **public_option(False))
        b.handle(d)
        self.assertTrue(self.answer(rest)[0])

    def test_the_button_answers_again_publicly(self):
        b, rest = self.bot()
        self.assertEqual(b.handle(press('share:player-count')), 'player-count')
        hidden, data = self.answer(rest)
        self.assertFalse(hidden)
        self.assertNotIn('components', data)
        self.assertIn('players online', data['content'])

    def test_the_button_checks_access_again(self):
        b, rest = self.bot()
        self.assertEqual(b.handle(press('share:status', uid='4300', roles=['1'])), 'denied')
        cb = rest.calls('/callback')
        self.assertEqual(cb[0][3]['data']['content'], DENIED)
        self.assertTrue(private(cb[0][3]))

    def test_unknown_or_malformed_presses_are_ignored(self):
        b, rest = self.bot(admin_api_token='x' * 32)
        for d in (press('share:rescue'), press('share:restore'), press('share:nope'), press('status'),
                  press('share:status '), press('share:status', component_type=3), press(''), press(None),
                  dict(press('share:status'), guild_id='1'), dict(press('share:status'), data='x'),
                  press('share:datacube:items:1:xx'), press('share:datacube:../x:1:en')):
            self.assertIsNone(b.handle(d), d['data'])
        self.assertEqual(rest.requests, [])

    def test_the_button_on_a_datacube_card_posts_that_card_for_anyone(self):
        b, rest = self.bot()
        b.datacube.http = dc = FakeDatacube()
        self.assertTrue(sb.Bot.is_datacube(press('share:datacube:items:44451:de')))
        self.assertEqual(b.handle(press('share:datacube:items:44451:de', uid='4400', roles=[])), 'datacube')
        hidden, data = self.answer(rest)
        self.assertFalse(hidden)
        self.assertNotIn('components', data)
        self.assertEqual(data['embeds'][0]['title'], 'Uralter Kern')
        self.assertIn('/items/44451', dc.requests[0][1])

    def test_a_datacube_press_for_an_unknown_type_is_ignored(self):
        b, rest = self.bot()
        b.datacube.http = dc = FakeDatacube()
        self.assertIsNone(b.handle(press('share:datacube:secrets:1:en')))
        self.assertEqual(rest.requests, [])
        self.assertEqual(dc.requests, [])


class ConfigTest(unittest.TestCase):
    def env_file(self, text, mode=0o600):
        d = tempfile.mkdtemp(dir=os.environ.get('TMPDIR'))
        path = os.path.join(d, 'bot.env')
        with open(path, 'w') as f:
            f.write(text)
        os.chmod(path, mode)
        return path

    BASE = f'DISCORD_BOT_TOKEN={TOKEN}\nDISCORD_GUILD_ID={GUILD}\n'

    def test_loads_with_defaults(self):
        cfg = sb.load_config(self.env_file(self.BASE))
        self.assertEqual(cfg.guild_id, GUILD)
        self.assertEqual(cfg.health_url, 'http://127.0.0.1:4002')
        self.assertIsNone(cfg.ptr_health_url)
        self.assertNotIn(TOKEN, repr(cfg))

    def test_refuses_a_file_readable_by_others(self):
        with self.assertRaises(sb.ConfigError):
            sb.load_config(self.env_file(self.BASE, 0o644))

    def test_refuses_a_missing_token_or_bad_ids_or_urls(self):
        for text in ('DISCORD_GUILD_ID=1\n', f'DISCORD_BOT_TOKEN={TOKEN}\nDISCORD_GUILD_ID=abc\n',
                     self.BASE + 'BEZGELOR_HEALTH_URL=file:///etc/passwd\n',
                     self.BASE + 'BEZGELOR_PTR_HEALTH_URL=ftp://x\n'):
            with self.assertRaises(sb.ConfigError):
                sb.load_config(self.env_file(text))

    def test_access_lists(self):
        cfg = sb.load_config(self.env_file(self.BASE + f'DISCORD_ALLOWED_ROLE_IDS={CONTRIBUTOR}, 55\n'
                                           'DISCORD_ADMIN_USER_IDS=4300\n'))
        self.assertEqual(cfg.allowed_role_ids, frozenset({CONTRIBUTOR, '55'}))
        self.assertEqual(cfg.admin_user_ids, frozenset({'4300'}))
        empty = sb.load_config(self.env_file(self.BASE))
        self.assertEqual((empty.allowed_role_ids, empty.admin_user_ids), (frozenset(), frozenset()))
        with self.assertRaises(sb.ConfigError):
            sb.load_config(self.env_file(self.BASE + 'DISCORD_ALLOWED_ROLE_IDS=Contributor\n'))

    def test_ptr_url(self):
        cfg = sb.load_config(self.env_file(self.BASE + 'BEZGELOR_PTR_HEALTH_URL=http://127.0.0.1:4012/\n'))
        self.assertEqual(cfg.ptr_health_url, 'http://127.0.0.1:4012')


class RegisterTest(unittest.TestCase):
    def test_registers_the_guild_commands_only_datacube_open_to_everyone(self):
        rest = FakeRest()
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            sb.register(config(), rest)
        put = [r for r in rest.requests if r[0] == 'PUT']
        self.assertEqual(len(put), 1)
        method, url, headers, body = put[0]
        self.assertEqual(url, f'{sb.API}/applications/{APP}/guilds/{GUILD}/commands')
        self.assertEqual(headers['Authorization'], f'Bot {TOKEN}')
        self.assertEqual(sorted(c['name'] for c in body), ['datacube', 'player-count', 'player-details', 'records', 'status'])
        for c in (c for c in body if c['name'] != 'datacube'):
            self.assertEqual(c['type'], 1)
            self.assertEqual(c['options'], [sb.PUBLIC_OPTION])        # only the optional public flag
            self.assertEqual(c['default_member_permissions'], '0')     # hidden by default; the bot still checks
        self.assertNotIn(TOKEN, out.getvalue())

    def test_datacube_is_open_to_everyone_with_a_query_a_type_and_a_language(self):
        rest = FakeRest()
        with contextlib.redirect_stdout(io.StringIO()):
            sb.register(config(), rest)
        cmd = [c for c in rest.requests[-1][3] if c['name'] == 'datacube'][0]
        self.assertNotIn('default_member_permissions', cmd)
        opts = {o['name']: o for o in cmd['options']}
        self.assertEqual(list(opts), ['query', 'type', 'language', 'public'])
        self.assertTrue(opts['query']['required'] and opts['query']['autocomplete'])
        self.assertFalse(opts['type'].get('required') or opts['language'].get('required'))
        self.assertEqual([c['value'] for c in opts['language']['choices']], ['en', 'de', 'fr'])
        self.assertIn('items', [c['value'] for c in opts['type']['choices']])


# -- /datacube ------------------------------------------------------------------------------------------------

DC_ITEM = {'id': 44451, 'n': 'Ancient Core', 'nd': 'Uralter Kern', 'nf': 'Noyau ancestral', 'quality': 4,
           'effective_level': 49, 'url': 'https://evil.example/phish', 'power': 245, 'binds_on': 2,
           'sold_for_amount': 1238643, 'sold_for_currency': 1, 'stacks': 1, 'jid': 32394, 'is_root': True,
           'family': {'n': 'Gear', 'nd': 'Ausrüstung', 'nf': 'Équipement'}, 'slot': {'n': 'ItemSlot-8'},
           'quests': [{'t': 'quests', 'id': 363, 'n': 'Open Heart', 'nd': 'Offenes Herz', 'a': 1}],
           'salvage': [{'t': 'items', 'id': i, 'n': f'Sign {i}', 'c': 3} for i in range(10)],
           'itemType': {'n': 'Support System', 'nd': 'Unterstützungssystem', 'nf': "Système d'assistance"},
           'category': {'n': 'Gear', 'nd': 'Ausrüstung', 'nf': 'Équipement'},
           'attrs': [{'a': 35, 'v': 176.4, 'n': 'Support Rating', 'nd': 'Unterstützungswert', 'nf': 'Indice'}],
           'flavor': 'Warm to the touch.', 'fd': 'Warm.', 'ff': 'Chaud.'}
DC_QUEST = {'id': 2216, 'n': 'Defenders of the Cube', 'nd': 'Verteidiger des Würfels', 'min_level': 42, 'level': 45,
            'is_exile': True, 'is_dominion': True, 'reward_xp': 27591, 'game_id': 7384,
            'category': {'n': 'Malgrave', 'nd': 'Jochgrab'}, 'episode': {'n': 'World Tasks', 'nd': 'Weltaufgaben'},
            'rewardCurrencies': [{'t': 'currencies', 'id': 1, 'n': 'Cash', 'a': 3878}],
            'summary': 'You found a dead human just inside <text Link="Location:32715">Exo-Lab</text>.',
            'zones': [{'n': 'unspecified', 'nd': 'Unspezifiziert'}, {'n': 'Exo-Lab XC42', 'nd': 'Exolabor XC42'}], 'givers': [{'n': 'Augmented Human'}],
            'rewardRep': [{'t': 'factions', 'id': 31, 'n': 'The Malgrave Territories', 'a': 147}],
            'objectives': [{'n': 'Destroy constructs inside <text Link="Location:1">Exo-Lab</text>'}]}


class FakeDatacube:
    """Datacube's API: answers by path, records every request, can be told to fail."""

    def __init__(self):
        self.requests = []
        self.search_rows = [
            {'type': 'items', 'id': 44451, 'name': 'Ancient Core', 'name_de': 'Uralter Kern', 'quality': 4},
            {'type': 'quests', 'id': 2216, 'name': 'Defenders of the Cube', 'name_de': 'Verteidiger des Würfels'},
        ]
        self.entries = {'/items/44451': DC_ITEM, '/quests/2216': DC_QUEST}
        self.fail = None          # an exception to raise, or a status code to answer with

    def __call__(self, method, url, headers, body=None, timeout=10):
        self.requests.append((method, url, dict(headers), timeout))
        if isinstance(self.fail, Exception):
            raise self.fail
        if self.fail:
            return self.fail, {}, b'{"error":{"status":%d}}' % self.fail
        path = url[len(sb.DATACUBE_API):].split('?')[0]
        if path == '/search':
            return 200, {}, json.dumps({'data': {'total': len(self.search_rows), 'results': self.search_rows}}).encode()
        if path in self.entries:
            return 200, {}, json.dumps({'data': self.entries[path]}).encode()
        return 404, {}, b'{"error":{"status":404}}'


def dc_interaction(query=None, language=None, kind=None, autocomplete=False, user=USER, roles=(), public=None,
                   **over):
    options = []
    for name, value in (('query', query), ('type', kind), ('language', language)):
        if value is not None:
            options.append({'name': name, 'type': 3, 'value': value, **({'focused': True} if autocomplete
                                                                          and name == 'query' else {})})
    if public is not None:
        options.append({'name': 'public', 'type': 5, 'value': public})
    d = interaction('datacube', member=member(user, roles=list(roles)), type=4 if autocomplete else 2)
    d['data']['options'] = options
    d.update(over)
    return d


class DatacubeTest(unittest.TestCase):
    def setUp(self):
        self.rest = FakeRest()
        self.clock = Clock()
        self.bot = sb.Bot(config(), self.rest, clock=self.clock)
        self.bot.application_id = APP
        self.dc = FakeDatacube()
        self.bot.datacube.http = self.dc

    def ask(self, **kw):
        self.rest.requests.clear()
        result = self.bot.handle(dc_interaction(**kw))
        return result

    def reply(self):
        """(the deferral, the edit): a private deferral, then the message."""
        cb = self.rest.calls('/callback')
        self.assertEqual(len(cb), 1)
        self.assertEqual(cb[0][3], {'type': 5, 'data': {'flags': 64}})  # private unless asked to post
        edit = self.rest.calls('/messages/@original')
        self.assertEqual(len(edit), 1)
        self.assertEqual(edit[0][0], 'PATCH')
        self.assertEqual(edit[0][3]['allowed_mentions'], {'parse': []})
        return edit[0][3]

    def test_a_private_card_carries_a_post_button_naming_the_entry_and_language(self):
        self.ask(query='items:44451', language='fr')
        data = self.reply()
        self.assertEqual(data['components'], sb.share_button('share:datacube:items:44451:fr', 'fr'))
        self.assertEqual(data['components'][0]['components'][0]['label'], 'Publier dans le salon')

    def test_public_posts_the_card_for_everyone_without_a_button(self):
        self.ask(query='items:44451', public=True)
        cb = self.rest.calls('/callback')
        self.assertEqual(cb[0][3], {'type': 5})
        data = self.rest.calls('/messages/@original')[0][3]
        self.assertIn('embeds', data)
        self.assertNotIn('components', data)

    def test_nothing_found_has_no_button(self):
        self.dc.search_rows = []
        self.ask(query='zzzz')
        self.assertNotIn('components', self.reply())

    def test_anyone_in_the_guild_is_answered_without_a_role(self):
        self.assertEqual(self.ask(query='ancient core', roles=()), 'datacube')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['title'], 'Ancient Core')

    def test_no_language_means_english(self):
        self.ask(query='items:44451')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['title'], 'Ancient Core')
        fields = {f['name']: f['value'] for f in embed['fields']}
        self.assertEqual(list(fields), ['Quality', 'Family', 'Category', 'Type', 'Item level', 'Power', 'Binding',
                                        'Sell price', 'Game ID', 'Stats', 'Quest reward', 'Salvages into', 'See also'])
        self.assertEqual(fields['Quality'], 'Excellent')
        self.assertEqual(fields['Power'], '245')
        self.assertEqual(fields['Binding'], 'Bind on equip')
        self.assertEqual(fields['Sell price'], '1p 23g 86s 43c')
        self.assertEqual(fields['Game ID'], '44451')
        self.assertEqual(fields['Stats'], 'Support Rating 176')
        self.assertEqual(fields['Salvages into'], 'Sign 0, Sign 1, Sign 2, Sign 3, Sign 4, Sign 5 +4 more')
        self.assertEqual(embed['description'], 'Warm to the touch.')
        self.assertIn('no guarantee', embed['footer']['text'])

    def test_german_and_french_replies(self):
        self.ask(query='items:44451', language='de')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['title'], 'Uralter Kern')
        fields = {f['name']: f['value'] for f in embed['fields']}
        self.assertEqual(fields['Qualität'], 'Exzellent')
        self.assertEqual(fields['Typ'], 'Unterstützungssystem')
        self.assertEqual(fields['Bindung'], 'Beim Ausrüsten gebunden')
        self.assertEqual(fields['Verkaufswert'], '1p 23g 86s 43c')
        self.assertEqual(fields['Questbelohnung'], 'Offenes Herz')
        self.assertIn('Siehe auch', fields)
        self.assertEqual(embed['description'], 'Warm.')
        self.ask(query='items:44451', language='fr')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['title'], 'Noyau ancestral')
        self.assertEqual(embed['description'], 'Chaud.')

    def test_an_unknown_language_falls_back_to_english(self):
        self.ask(query='items:44451', language='klingon')
        self.assertEqual(self.reply()['embeds'][0]['title'], 'Ancient Core')

    def test_a_missing_translation_falls_back_to_english(self):
        self.ask(query='quests:2216', language='fr')
        self.assertEqual(self.reply()['embeds'][0]['title'], 'Defenders of the Cube')

    def test_a_chosen_suggestion_is_fetched_directly_and_lists_others_of_the_same_name(self):
        self.ask(query='items:44451')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['title'], 'Ancient Core')
        self.assertEqual([r[1][len(sb.DATACUBE_API):] for r in self.dc.requests],
                         ['/items/44451', '/search?q=Ancient+Core&limit=5'])
        also = [f for f in embed['fields'] if f['name'] == 'See also'][0]['value']
        self.assertEqual(also, '[Defenders of the Cube](https://datacube.nexus/#/quests/2216)')  # itself left out

    def test_the_same_name_list_is_best_effort(self):
        self.ask(query='items:44451')
        self.reply()
        self.dc.requests.clear()
        self.bot.datacube.cache.clear()
        real = self.dc.__call__
        self.bot.datacube.http = lambda m, url, *a: ((500, {}, b'') if '/search' in url else real(m, url, *a))
        self.ask(query='items:44451', user='4001')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['title'], 'Ancient Core')
        self.assertNotIn('See also', [f['name'] for f in embed['fields']])

    def test_typed_text_searches_and_lists_the_other_matches(self):
        self.ask(query='ancient')
        embed = self.reply()['embeds'][0]
        also = [f for f in embed['fields'] if f['name'] == 'See also'][0]['value']
        self.assertEqual(also, '[Defenders of the Cube](https://datacube.nexus/#/quests/2216)')
        self.assertIn('/search?q=ancient&limit=5', self.dc.requests[0][1])

    def test_the_type_option_narrows_the_search(self):
        self.ask(query='ancient', kind='quests')
        self.assertIn('type=quests', self.dc.requests[0][1])
        self.ask(query='ancient', kind='not-a-type')
        self.assertNotIn('type=', self.dc.requests[-1][1])

    def test_the_link_is_built_from_type_and_id_never_from_the_answer(self):
        self.ask(query='items:44451')
        embed = self.reply()['embeds'][0]
        self.assertEqual(embed['url'], 'https://datacube.nexus/#/items/44451')
        self.assertNotIn('evil.example', json.dumps(embed))

    def test_unspecified_zones_are_left_out_in_every_language(self):
        self.ask(query='quests:2216', language='de')
        fields = {f['name']: f['value'] for f in self.reply()['embeds'][0]['fields']}
        self.assertEqual(fields['Gebiete'], 'Exolabor XC42')

    def test_item_quality_sets_the_colour_and_a_quest_shows_its_facts(self):
        self.ask(query='items:44451')
        self.assertEqual(self.reply()['embeds'][0]['color'], sb.QUALITY_COLORS[4])
        self.ask(query='quests:2216')
        embed = self.reply()['embeds'][0]
        fields = {f['name']: f['value'] for f in embed['fields']}
        self.assertEqual(fields['Level'], '45')
        self.assertEqual(fields['Minimum level'], '42')
        self.assertEqual(fields['Category'], 'Malgrave')
        self.assertEqual(fields['Episode'], 'World Tasks')
        self.assertEqual(fields['Faction'], 'Both factions')
        self.assertEqual(fields['XP'], '27,591')
        self.assertEqual(fields['Game ID'], '7384')
        self.assertEqual(fields['Zones'], 'Exo-Lab XC42')                  # "unspecified" is left out
        self.assertEqual(fields['Currencies'], '38s 78c')                  # credits are money
        self.assertEqual(fields['Reputation'], 'The Malgrave Territories +147')
        self.assertEqual(fields['Quest giver'], 'Augmented Human')
        self.assertEqual(fields['Objectives'], '• Destroy constructs inside Exo-Lab')
        self.assertNotIn('<', json.dumps(embed))                          # markup tags are gone

    def test_text_from_datacube_cannot_ping_link_or_format(self):
        self.dc.entries['/items/1'] = {'id': 1, 'n': '@everyone <@123> **bold**',
                                       'flavor': 'see [here](http://evil.example) or <https://evil.example> `x`'}
        self.ask(query='items:1')
        edit = self.reply()
        embed = edit['embeds'][0]
        self.assertEqual(edit['allowed_mentions'], {'parse': []})
        self.assertNotIn('[here](', embed['description'])
        self.assertNotIn('<https', embed['description'])
        self.assertIn('\\*\\*bold\\*\\*', embed['title'])
        self.assertNotIn('<@123>', embed['title'])

    def test_nothing_found_does_not_echo_the_query(self):
        self.dc.search_rows = []
        self.ask(query='zzzz secret words')
        edit = self.reply()
        self.assertEqual(edit['content'], sb.LABELS['en']['none'])
        self.assertNotIn('zzzz', json.dumps(edit))
        self.ask(query='zzzz', language='de')
        self.assertEqual(self.reply()['content'], sb.LABELS['de']['none'])

    def test_a_reference_to_an_unknown_entry_says_nothing_found(self):
        self.ask(query='items:999')
        self.assertEqual(self.reply()['content'], sb.LABELS['en']['none'])
        self.ask(query='bogus:5')                    # not a type: treated as text, searched, first hit shown
        self.assertIn('embeds', self.reply())

    def test_one_line_text_and_a_short_query_do_not_reach_datacube(self):
        self.dc.requests.clear()
        self.ask(query='a')
        self.assertEqual(self.reply()['content'], sb.LABELS['en']['none'])
        self.assertEqual(self.dc.requests, [])

    def test_results_are_cached_for_ten_minutes(self):
        self.ask(query='items:44451')
        self.assertEqual(len(self.dc.requests), 2)                         # the entry and its same-name search
        self.ask(query='items:44451', user='4001')
        self.assertEqual(len(self.dc.requests), 2)
        self.clock.t += sb.DATACUBE_CACHE_SECONDS + 1
        self.ask(query='items:44451', user='4002')
        self.assertEqual(len(self.dc.requests), 4)

    def test_when_datacube_is_down_the_reply_says_so_and_it_is_left_alone_for_a_while(self):
        self.dc.fail = OSError('refused')
        self.ask(query='ancient')
        self.assertEqual(self.reply()['content'], sb.LABELS['en']['down'])
        self.assertEqual(len(self.dc.requests), 1)
        self.ask(query='another thing', user='4001')
        self.assertEqual(self.reply()['content'], sb.LABELS['en']['down'])
        self.assertEqual(len(self.dc.requests), 1)                          # no second call during the pause
        self.clock.t += sb.DATACUBE_BREAKER_SECONDS + 1
        self.dc.fail = None
        self.ask(query='ancient', user='4002')
        self.assertIn('embeds', self.reply())

    def test_a_429_or_a_server_error_or_garbage(self):
        for fail, key in ((429, 'busy'), (500, 'down')):
            self.setUp()
            self.dc.fail = fail
            self.ask(query='ancient')
            self.assertEqual(self.reply()['content'], sb.LABELS['en'][key])
        self.setUp()
        self.bot.datacube.http = lambda *a, **k: (200, {}, b'<html>not json</html>')
        self.ask(query='ancient')
        self.assertEqual(self.reply()['content'], sb.LABELS['en']['down'])

    def test_the_request_budget_protects_datacube(self):
        sb_budget = sb.DATACUBE_BUDGET[0]
        for i in range(sb_budget):
            self.dc.entries[f'/items/{i + 10}'] = {'id': i + 10, 'n': f'Thing {i}'}
        for i in range(sb_budget):
            self.bot.datacube.entry('items', i + 10)
        self.dc.entries['/items/5'] = {'id': 5, 'n': 'One more'}
        self.ask(query='items:5')
        self.assertEqual(self.reply()['content'], sb.LABELS['en']['busy'])

    def test_users_are_rate_limited_like_the_other_commands(self):
        for _ in range(3):
            self.assertEqual(self.ask(query='items:44451'), 'datacube')
        self.assertEqual(self.ask(query='items:44451'), 'limited')
        cb = self.rest.calls('/callback')[0][3]
        self.assertEqual(cb['data']['flags'], 64)                           # only they see it
        self.assertEqual(cb['data']['content'], sb.TOO_MANY)

    def test_only_this_guild_and_this_application_are_answered(self):
        for over in ({'guild_id': '999'}, {'guild_id': None}, {'application_id': '777'}, {'token': 'bad token!'}):
            self.rest.requests.clear()
            self.assertIsNone(self.bot.handle(dc_interaction(query='ancient', **over)))
            self.assertEqual(self.rest.requests, [])
        d = dc_interaction(query='ancient')
        d['member'] = None
        self.assertIsNone(self.bot.handle(d))                               # a direct message has no member
        self.assertEqual(self.dc.requests, [])

    # autocomplete

    def test_autocomplete_suggests_names_with_type_and_id_values(self):
        self.assertEqual(self.ask(query='ancient', autocomplete=True), 'autocomplete')
        cb = self.rest.calls('/callback')[0][3]
        self.assertEqual(cb['type'], 8)
        self.assertEqual(cb['data']['choices'], [
            {'name': 'Ancient Core (items)', 'value': 'items:44451'},
            {'name': 'Defenders of the Cube (quests)', 'value': 'quests:2216'}])
        self.assertIn('limit=10', self.dc.requests[0][1])

    def test_autocomplete_follows_the_language_and_type(self):
        self.ask(query='ancient', language='de', kind='items', autocomplete=True)
        cb = self.rest.calls('/callback')[0][3]
        self.assertEqual(cb['data']['choices'][0]['name'], 'Uralter Kern (items)')
        self.assertIn('type=items', self.dc.requests[0][1])

    def test_autocomplete_answers_with_no_choices_when_it_cannot_help(self):
        self.ask(query='a', autocomplete=True)                              # too short: Datacube is not asked
        self.assertEqual(self.rest.calls('/callback')[0][3]['data']['choices'], [])
        self.assertEqual(self.dc.requests, [])
        self.dc.fail = OSError('down')
        self.ask(query='ancient', autocomplete=True)
        self.assertEqual(self.rest.calls('/callback')[0][3], {'type': 8, 'data': {'choices': []}})

    def test_autocomplete_is_limited_per_user_but_far_less_tightly(self):
        for i in range(sb.AUTOCOMPLETE_USER[0]):
            self.ask(query=f'ancient{i % 3}', autocomplete=True)
        self.ask(query='ancient', autocomplete=True)
        self.assertEqual(self.rest.calls('/callback')[0][3]['data']['choices'], [])

    def test_autocomplete_never_uses_the_command_budget_of_the_user(self):
        for i in range(10):
            self.ask(query='ancient core', autocomplete=True)
        self.assertEqual(self.ask(query='items:44451'), 'datacube')

    def test_choice_names_are_plain_text_within_discords_limits(self):
        self.dc.search_rows = [{'type': 'items', 'id': 1, 'name': 'x' * 300}] + \
            [{'type': 'items', 'id': i, 'name': f'n{i}'} for i in range(2, 40)]
        self.ask(query='xx', autocomplete=True)
        choices = self.rest.calls('/callback')[0][3]['data']['choices']
        self.assertTrue(all(len(c['name']) <= 100 and len(c['value']) <= 100 for c in choices))
        self.assertLessEqual(len(choices), 25)

    def test_rows_with_unknown_types_or_bad_ids_are_dropped(self):
        self.dc.search_rows = [{'type': 'ssrf', 'id': 1, 'name': 'a'}, {'type': 'items', 'id': 'x', 'name': 'b'},
                               {'type': 'items', 'id': True, 'name': 'c'}, {'type': 'items', 'id': 5, 'name': 'ok'}]
        self.ask(query='ancient', autocomplete=True)
        choices = self.rest.calls('/callback')[0][3]['data']['choices']
        self.assertEqual([c['value'] for c in choices], ['items:5'])

    # routing and the other commands

    def test_datacube_has_its_own_route_and_never_touches_the_health_api_or_the_admin_check(self):
        self.assertTrue(sb.Bot.is_datacube(dc_interaction(query='x')))
        self.assertTrue(sb.Bot.is_datacube(dc_interaction(query='x', autocomplete=True)))
        self.assertFalse(sb.Bot.is_datacube(interaction('status')))
        self.assertFalse(sb.Bot.is_datacube(interaction('datacube', type=3)))
        self.assertFalse(sb.Bot.is_datacube(None))
        self.bot.health_http = lambda *a, **k: self.fail('the health API was called')
        self.ask(query='items:44451')

    def test_status_and_players_stay_restricted_to_allowed_members(self):
        d = interaction('status', member=member(USER, roles=[]))
        self.assertEqual(self.bot.handle(d), 'denied')
        for i, name in enumerate(('player-count', 'player-details', 'records')):
            d = interaction(name, member=member(str(4500 + i), roles=[]))
            self.assertEqual(self.bot.handle(d), 'denied')

    def test_datacube_requests_carry_only_the_search_words(self):
        self.ask(query='ancient core', user='4242', roles=['555'])
        for method, url, headers, timeout in self.dc.requests:
            self.assertEqual(method, 'GET')
            self.assertTrue(url.startswith(sb.DATACUBE_API))
            for secret in ('4242', '555', GUILD, ITOKEN, TOKEN):
                self.assertNotIn(secret, url + json.dumps(headers))
            self.assertNotIn('Authorization', headers)
            self.assertLessEqual(timeout, 3)

    def test_the_counts_line_covers_datacube_and_holds_no_text(self):
        self.ask(query='items:44451')
        self.ask(query='ancient', autocomplete=True)
        stream = io.StringIO()
        handler = logging.StreamHandler(stream)
        sb.LOG.addHandler(handler)
        sb.LOG.setLevel(logging.INFO)
        self.addCleanup(sb.LOG.removeHandler, handler)
        self.bot.log_counts()
        text = stream.getvalue()
        self.assertIn('datacube: answered 1, suggestions 1', text)
        self.assertNotIn('ancient', text)
        self.assertNotIn(USER, text)


class DatacubeTextTest(unittest.TestCase):
    def test_plain_strips_markup_controls_and_escapes_markdown(self):
        self.assertEqual(sb.plain('a <text Link="x">b</text> c', 50), 'a b c')
        self.assertEqual(sb.plain('inside<text Link="x">Exo-Lab</text>. Then', 50), 'inside Exo-Lab. Then')
        self.assertEqual(sb.plain('x\x00y\n\n\n\nz', 50), 'xy\n\nz')
        self.assertEqual(sb.plain('*b* _i_ ~s~ `c` |p| > q [l](u) #h', 80),
                         '\\*b\\* \\_i\\_ \\~s\\~ \\`c\\` \\|p\\| \\> q \\[l\\](u) \\#h')
        self.assertEqual(sb.plain('<text Link="unclosed', 50), '')
        self.assertEqual(sb.plain(None, 5), '')
        self.assertEqual(sb.plain('abcdefghij', 5), 'abcd…')

    def test_money_numbers_and_references(self):
        self.assertEqual(sb.money(8643, 1, 'en'), '86s 43c')
        self.assertEqual(sb.money(10000, None, 'en'), '1g')
        self.assertEqual(sb.money(10000, 2, 'fr'), '10,000 Renommée')
        self.assertEqual(sb.money(5, 99, 'en'), '5 #99')
        self.assertEqual(sb.money(0, 1, 'en'), '')
        self.assertEqual(sb.fmt_number(1.5000001), '1.5')
        self.assertEqual(sb.fmt_number(98971216), '98,971,216')
        self.assertEqual(sb.fmt_number(True), '')
        self.assertEqual(sb.game_id(7384), '7384')
        self.assertEqual(sb.game_id('x'), '')
        self.assertTrue(sb.REFERENCE.fullmatch('items:123'))
        self.assertFalse(sb.REFERENCE.fullmatch('items:12/../x'))

    def test_unknown_entries_still_get_a_title_and_a_description(self):
        embed = sb.build_embed('titles', {'id': 1, 'n': 'The Sentinel ', 'group': 'Adventures'}, 'en')
        self.assertEqual(embed['title'], 'The Sentinel')
        self.assertEqual(embed['fields'], [{'name': 'Group', 'value': 'Adventures', 'inline': True}])

    def test_every_kind_has_its_facts(self):
        creature = sb.build_embed('creatures', {'id': 1, 'n': 'Raxen', 'level_min': 22, 'level_max': 50, 'rank': 1,
                                                'eliteness': 2, 'health_min': 9875, 'health_max': 98971216,
                                                'shield': 5, 'interrupt_armor_max': 18, 'is_vendor': True,
                                                'zone': {'t': 'zones', 'id': 2, 'n': 'Whitevale'}}, 'en')
        f = {x['name']: x['value'] for x in creature['fields']}
        self.assertEqual(f, {'Zone': 'Whitevale', 'Level': '22 – 50', 'Rank': 'Minion', 'Group size': 'Dungeon',
                             'Health': '9,875 – 98,971,216', 'Shield': '5', 'Interrupt armor': '18', 'Vendor': 'Yes'})
        spell = sb.build_embed('spells', {'id': 1, 'n': 'Orbitron', 'classid': 36, 'tier': 1, 'castinfo': '1.5 sec',
                                          'rangemax': 25, 'cooldown': '8s', 'target': 'Self', 'school': 2,
                                          'game_id': 71060}, 'fr')
        f = {x['name']: x['value'] for x in spell['fields']}
        self.assertEqual(f['Classe'], 'Guerrier')
        self.assertEqual(f['Portée'], '0 – 25 m')
        self.assertEqual(f['École'], 'Magie')
        self.assertEqual(f['ID de jeu'], '71060')
        sky = sb.build_embed('skies', {'id': 14, 'n': 'Cold', 'cost': 10000, 'currency_id': 2, 'game_id': 95}, 'en')
        self.assertEqual({x['name']: x['value'] for x in sky['fields']}, {'Price': '10,000 Renown', 'Game ID': '95'})

    def test_a_huge_entry_stays_within_discords_embed_limits(self):
        big = {'id': 2, 'n': 'Whitevale', 'description': 'x' * 5000,
               **{k: [{'t': 'creatures', 'id': i, 'n': f'Creature with a long name {i}'} for i in range(300)]
                  for k in sb.RELATIONS}}
        embed = sb.build_embed('zones', big, 'en', [('zones', i, 'n' * 80) for i in range(10)])
        size = len(embed['title']) + len(embed.get('description', '')) + len(embed['footer']['text']) + sum(
            len(f['name']) + len(f['value']) for f in embed['fields'])
        self.assertLessEqual(size, 6000)
        self.assertLessEqual(len(embed['fields']), 25)
        self.assertTrue(all(len(f['value']) <= 1024 for f in embed['fields']))
        embed = sb.build_embed('datacubes', {'id': 1, 'n': 'Entry', 'description': 'Ohmna'}, 'de')
        self.assertEqual(embed['description'], 'Ohmna')
        self.assertNotIn('fields', embed)



# -- /records ---------------------------------------------------------------------------------------------------

TODAY = datetime.date(2026, 12, 7)
FAKE_PSQL = '''#!{python}
"""A stand-in for psql: records each call and prints canned rows; exits non-zero when told to."""
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
sql = sys.stdin.read()
with open(os.path.join(here, 'calls.jsonl'), 'a') as f:
    f.write(json.dumps({{'argv': sys.argv[1:], 'stdin': sql,
                        'env': {{k: v for k, v in os.environ.items() if k.startswith('PG')}}}}) + '\\n')
if os.path.exists(os.path.join(here, 'exitcode')):
    sys.stderr.write('psql: error: connection to server on socket failed: password=hunter2\\n')
    sys.exit(int(open(os.path.join(here, 'exitcode')).read()))
which = 'recent' if '-- bezgelor records: recent' in sql else 'history'
sys.stdout.write(open(os.path.join(here, which + '.tsv')).read())
'''


def ago(n):
    return (TODAY - datetime.timedelta(days=n)).isoformat()


def canned(daily, peaks=None, streak=8, today=TODAY):
    """(recent rows, history rows) as the two queries print them. `daily` is {days ago: {metric: count}}; like the
    real query, a day with any row gets every metric (0 when absent) and a day with no row at all gets nothing."""
    peaks = peaks or {}
    recent = [f'today\t{today.isoformat()}\t\t0']
    history = []
    for n, values in sorted(daily.items()):
        for key in sb.METRIC_KEYS:
            v = values.get(key, 0)
            if n <= 8:
                recent.append(f'day\t{ago(n)}\t{key}\t{v}')
            if n >= 1:
                history.append(f'hday\t{ago(n)}\t{key}\t{v}')
    for n, v in sorted(peaks.items()):
        if n <= 8:
            recent.append(f'peak\t{ago(n)}\tplayers\t{v}')
        if n >= 1:
            history.append(f'hpeak\t{ago(n)}\tplayers\t{v}')
    if streak is not None:
        history.append(f'streak\t\trunning\t{streak}')
    return '\n'.join(recent) + '\n', '\n'.join(history) + '\n'


def line(text, label):
    found = [l for l in text.split('\n') if f' {label}:' in l]
    assert len(found) == 1, (label, text)
    return found[0]


class RecordsTest(unittest.TestCase):
    """/records: the daily numbers from the production database through a read-only psql. psql is a stub executable
    printing canned rows; Discord is FakeRest."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='fake-psql-')
        self.addCleanup(lambda: __import__('shutil').rmtree(self.dir, ignore_errors=True))
        self.psql = os.path.join(self.dir, 'psql')
        with open(self.psql, 'w') as f:
            f.write(FAKE_PSQL.format(python=sys.executable))
        os.chmod(self.psql, 0o700)
        self.h = FakeHealth()
        self.addCleanup(self.h.shutdown)

    def serve(self, daily, peaks=None, **kw):
        recent, history = canned(daily, peaks, **kw)
        for name, text in (('recent', recent), ('history', history)):
            with open(os.path.join(self.dir, name + '.tsv'), 'w') as f:
                f.write(text)

    def fail_db(self, code=2):
        with open(os.path.join(self.dir, 'exitcode'), 'w') as f:
            f.write(str(code))

    def calls(self):
        path = os.path.join(self.dir, 'calls.jsonl')
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return [json.loads(l) for l in f]

    def bot(self, rest=None, clock=None, **cfg):
        rest = rest or FakeRest()
        b = sb.Bot(config(health_url=self.h.url, records_psql=self.psql, **cfg), rest, clock=clock or Clock())
        b.application_id = APP
        return b, rest

    def ask(self, b, rest, **over):
        self.assertEqual(b.handle(interaction('records', **over)), 'records')
        cb = rest.calls('/callback')[-1]
        self.assertEqual(cb[3], {'type': 5, 'data': {'flags': 64}})     # deferred and private by default
        edit = rest.calls('/messages/@original')[-1]
        self.assertEqual(edit[0], 'PATCH')
        data = edit[3]
        self.assertEqual(data['allowed_mentions'], {'parse': []})
        return data['content']

    def week(self, **over):
        """Nine full days of numbers; day 5 holds the best logins."""
        daily = {n: {'logins': 100, 'created': 20, 'quests': 80, 'kills': 1000, 'deaths': 7, 'levels': 30,
                     'money_in': 500000, 'money_out': 200000, 'mails': 3, 'events': 10, 'dungeon_bosses': 2,
                     'expedition_bosses': 1, 'raid_bosses': 0} for n in range(0, 10)}
        daily[5]['logins'] = 300
        for n, values in over.items():
            daily[n].update(values)
        return daily

    def test_marks_up_down_flat_and_first_record(self):
        daily = self.week()
        for n in daily:
            daily[n]['mails'] = 0
        daily[1].update(logins=120, quests=50, mails=5, money_in=1000000, events=1500, dungeon_bosses=3)
        daily[8].update(logins=120, events=10)
        daily[0].update(mails=4)
        self.serve(daily, peaks={n: 30 for n in range(0, 10)})
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertIn('DoD 🔼 +20%', line(text, 'Logins'))
        self.assertIn('WoW ➖', line(text, 'Logins'))
        self.assertIn('🏆 best 300 (Wed 2 Dec)', line(text, 'Logins'))
        self.assertIn('**50**', line(text, 'Quests completed'))
        self.assertIn('DoD 🔽 −38%', line(text, 'Quests completed'))
        self.assertIn('DoD ➖', line(text, 'Player deaths'))
        mails = line(text, 'Player mails sent')
        self.assertIn('**5**', mails)
        self.assertIn('DoD no data yet', mails)                          # nothing counted before yesterday
        self.assertIn('🏆 first record', mails)
        self.assertIn('🏆 new best', line(text, 'Gold earned'))
        self.assertIn('**100 gold**', line(text, 'Gold earned'))                # 1,000,000 copper
        self.assertIn('WoW 🔼 ×150', line(text, 'Public events finished (per player)'))   # ten times or more
        self.assertIn('**3**', line(text, 'Dungeon bosses defeated'))
        self.assertIn('DoD 🔼 +50%', line(text, 'Dungeon bosses defeated'))
        raids = line(text, 'Raid bosses defeated')
        self.assertIn('**0**', raids)                                        # zero is a fine answer for raids
        self.assertIn('🏆 none yet', raids)                                   # not "best 0"
        self.assertIn('DoD ➖', raids)
        self.assertIn('Sun 6 Dec', text)                                 # the day reported, in UTC
        self.assertIn('UTC', text)
        self.assertLessEqual(len(text), 2000)

    def test_money_is_shown_in_gold_and_silver_by_its_in_game_names(self):
        daily = self.week()
        daily[5]['money_out'] = 5001918                                     # the best day: 500 gold
        daily[2]['money_out'] = 9000
        daily[1].update(money_in=12904707, money_out=4500)                # 1,290 gold earned; 45 silver spent
        self.serve(daily)
        b, rest = self.bot()
        text = self.ask(b, rest)
        earned = line(text, 'Gold earned')
        self.assertIn('**1,290 gold**', earned)
        spent = line(text, 'Gold spent')
        self.assertIn('**45 silver**', spent)
        self.assertIn('DoD 🔽 −50%', spent)                                  # percentages from the copper amounts
        self.assertIn('🏆 best 500 gold (Wed 2 Dec)', spent)
        self.assertNotIn(sb.DATABASE_MONEY_NAME.rstrip('s'), text.lower())     # the database's name, never shown
        self.assertNotIn('copper', earned + spent)
        # no definition of earned and spent in the reply: they are fun metrics, a definition can be asked for
        self.assertFalse([l for l in text.split('\n') if l.startswith('💡')])
        self.assertNotIn('between players', text)

    def test_plain_words_in_the_header_and_no_deleted_characters_line(self):
        self.serve(self.week())
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertIn('day-over-day', text)
        self.assertIn('week-over-week', text)
        self.assertNotIn('Deleted', text)
        self.assertNotIn('character.deleted', sb.RECENT_SQL + sb.HISTORY_SQL)

    def test_three_boss_lines_each_with_its_own_count(self):
        daily = self.week()
        daily[1].update(dungeon_bosses=4, expedition_bosses=104, raid_bosses=0)
        self.serve(daily)
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertIn('**4**', line(text, 'Dungeon bosses defeated'))
        self.assertIn('**104**', line(text, 'Expedition and adventure bosses defeated'))
        self.assertIn('**0**', line(text, 'Raid bosses defeated'))
        self.assertIn('🏹', line(text, 'Expedition and adventure bosses defeated'))
        self.assertIn('**113**', line(text, 'Expedition and adventure bosses defeated (all time)'))  # 1 a day + 104

    def test_each_world_counts_in_one_line_only(self):
        """Fragment Zero (an expedition) only in the expedition count, Stormtalon's Lair (a dungeon) only in the
        dungeon count, Datascape only in the raid count: each count's FILTER lists exactly its group's pairs."""
        clauses = {g: sb.boss_pairs(g) for g in sb.BOSSES}
        for alias, group in (('dungeon_bosses', 'dungeon'), ('expedition_bosses', 'expedition'),
                             ('raid_bosses', 'raid')):
            self.assertIn(f'IN ({clauses[group]})) AS {alias}', sb.RECENT_SQL)
        self.assertIn("(3180, '67522')", clauses['expedition'])            # Life-Overseer, Fragment Zero
        self.assertNotIn('(3180, ', clauses['dungeon'] + clauses['raid'])
        self.assertIn("(382, '17163')", clauses['dungeon'])                # Stormtalon
        self.assertNotIn('(382, ', clauses['expedition'] + clauses['raid'])
        self.assertIn("(1333, '30505')", clauses['raid'])                  # Avatus
        self.assertNotIn('(1333, ', clauses['dungeon'] + clauses['expedition'])
        self.assertEqual(sorted(w for w, _s, _i in sb.BOSSES['dungeon']), [382, 1263, 1271, 1336, 2980, 3173])

    def test_the_reply_fits_discord_even_with_huge_numbers(self):
        """2,000 characters at most, counted in UTF-16 units (emoji count double there), so Discord never refuses
        the edit; the optional parts go first."""
        daily = self.week()
        for n in daily:
            for k in daily[n]:
                daily[n][k] = 9876543210 + n                            # ten-digit counts and billions of gold
        daily[1] = {k: v * 3 for k, v in daily[1].items()}
        self.serve(daily, peaks={n: 123456 for n in range(0, 10)})
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertLessEqual(len(text.encode('utf-16-le')) // 2, 2000)
        self.assertIn('Logins', text)
        self.assertIn('Public events finished (per player)', text)

    def test_there_is_no_money_note(self):
        self.assertFalse(hasattr(sb, 'MONEY_NOTE'))

    def test_boss_totals_all_time(self):
        self.serve(self.week())
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertIn('**20**', line(text, 'Dungeon bosses defeated (all time)'))   # 2 a day for 10 days
        self.assertIn('**0**', line(text, 'Raid bosses defeated (all time)'))

    def test_the_headline_peaks_and_the_cumulative_totals(self):
        daily = self.week()
        self.serve(daily, peaks={0: 20, 1: 46, 2: 38, 6: 38, 7: 5, 8: 3, 9: 1}, streak=8)
        b, rest = self.bot()
        text = self.ask(b, rest)
        head = line(text, 'Today so far')
        self.assertIn('**20**', head)
        self.assertIn('yesterday **46**', head)
        self.assertIn('same day last week **5**', head)
        self.assertIn('All-time peak: **46** on Sun 6 Dec', text)
        self.assertIn('**8 days**', line(text, 'Longest login streak running'))
        # quests: 80 a day for days 9..1 plus today's 80
        self.assertIn('**800**', line(text, 'Quests completed (all time)'))
        self.assertIn('**300**', line(text, 'Levels gained (all time)'))

    def test_a_day_with_no_rows_counts_as_zero(self):
        daily = self.week()
        del daily[1]                                                     # the server was down all day
        self.serve(daily, peaks={n: 30 for n in range(0, 10) if n != 1})
        b, rest = self.bot()
        text = self.ask(b, rest)
        logins = line(text, 'Logins')
        self.assertIn('**0**', logins)
        self.assertIn('DoD 🔽 −100%', logins)
        self.assertIn('yesterday **0**', line(text, 'Today so far'))

    def test_week_over_week_says_no_data_yet_while_the_history_is_shorter_than_a_week(self):
        daily = {n: v for n, v in self.week().items() if n <= 3}
        self.serve(daily, peaks={n: 10 for n in range(0, 4)})
        b, rest = self.bot()
        text = self.ask(b, rest)
        logins = line(text, 'Logins')
        self.assertIn('DoD ➖', logins)
        self.assertIn('WoW no data yet', logins)
        self.assertIn('same day last week no data yet', line(text, 'Today so far'))

    def test_a_milestone_is_noted_when_a_total_crosses_a_round_number(self):
        daily = self.week()
        for n in daily:
            daily[n]['quests'] = 0
        daily[2]['quests'] = 39950
        daily[1]['quests'] = 100
        daily[0]['quests'] = 10
        self.serve(daily)
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertIn('🎉', text)
        self.assertIn('40,000', text)
        # The milestone sits on the same line as the total it belongs to, worded as a crossing.
        quests = line(text, 'Quests completed (all time)')
        self.assertIn('🎉 passed **40,000** since yesterday', quests)
        # And never as a line of its own at the bottom.
        self.assertFalse([ln for ln in text.splitlines() if ln.startswith('🎉')])

    def test_a_total_that_did_not_cross_a_round_number_has_no_milestone_mark(self):
        daily = self.week()
        for n in daily:
            daily[n]['quests'] = 0
        daily[2]['quests'] = 31000
        daily[1]['quests'] = 100
        daily[0]['quests'] = 10
        self.serve(daily)
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertNotIn('🎉', line(text, 'Quests completed (all time)'))

    def test_the_database_failing_answers_unavailable(self):
        self.serve(self.week())
        self.fail_db()
        b, rest = self.bot()
        text = self.ask(b, rest)
        self.assertEqual(text, 'Bezgelor records are unavailable right now.')
        self.assertNotIn('hunter2', text)

    def test_unavailable_without_psql_and_on_garbage(self):
        b, rest = self.bot()
        b.cfg.records_psql = os.path.join(self.dir, 'no-such-psql')
        b.records.psql = b.cfg.records_psql
        self.assertEqual(self.ask(b, rest), sb.RECORDS_UNAVAILABLE)
        self.serve(self.week())
        with open(os.path.join(self.dir, 'recent.tsv'), 'a') as f:
            f.write('day\t2026-12-06\tlogins\tSomePlayerName\n')       # not a count: the whole answer is refused
        b, rest = self.bot()
        self.assertEqual(self.ask(b, rest), sb.RECORDS_UNAVAILABLE)

    def test_the_queries_are_constant_read_only_and_carry_no_input(self):
        self.serve(self.week())
        b, rest = self.bot()
        data = {'id': '7000', 'name': 'records', 'type': 1,
                'options': [{'name': 'x', 'type': 3, 'value': "'; DROP TABLE characters; --"}]}
        self.ask(b, rest, data=data, member=member(USER, username="Robert'); DROP TABLE--"))
        calls = self.calls()
        self.assertEqual(len(calls), 2)
        self.assertEqual(sb.RECORDS_QUERIES, (sb.RECENT_SQL, sb.HISTORY_SQL))
        for c in calls:
            self.assertIn(c['stdin'], sb.RECORDS_QUERIES)               # byte for byte one of the constants
            self.assertTrue(c['stdin'].lstrip().split('\n')[1].startswith('SET default_transaction_read_only = on'))
            self.assertIn('default_transaction_read_only=on', c['env']['PGOPTIONS'])
            # its own OS user over the local socket (peer authentication): no password, no connection string
            self.assertEqual(c['argv'], ['-h', '/var/run/postgresql', '-d', 'bezgelor_production',
                                         '-U', 'bezgelor-discord',
                                         '-X', '-q', '-A', '-t', '-F', '\t', '-v', 'ON_ERROR_STOP=1', '-f', '-'])
            self.assertEqual(sorted(k for k in c['env'] if k not in ('PGOPTIONS', 'PGAPPNAME', 'PGCONNECT_TIMEOUT')),
                             [])
            joined = json.dumps(c)
            self.assertNotIn('DROP', joined)
            self.assertNotIn(USER, joined)
        for sql in sb.RECORDS_QUERIES:
            self.assertNotIn('{', sql)
            self.assertNotIn('%', sql)
            self.assertNotIn('INSERT', sql.upper())
            self.assertNotIn('UPDATE', sql.upper())
            self.assertIsNone(re.search(r'\b(DELETE|DROP|ALTER|CREATE|GRANT|COPY|TRUNCATE)\b', sql.upper()))
        self.assertIn('occurred_at >=', sb.RECENT_SQL)                  # recent rows only: the partitions prune
        # the boss counts read only encounter.defeated rows, in their own subquery (a DISTINCT over every event row
        # would make the daily query several times slower)
        self.assertIn("WHERE type = 'encounter.defeated' AND occurred_at", sb.RECENT_SQL)
        self.assertNotIn("'encounter.defeated', 'combat.death'", sb.RECENT_SQL)
        self.assertIn('occurred_at <', sb.HISTORY_SQL)

    def test_no_player_identifier_reaches_the_reply(self):
        self.serve(self.week())
        b, rest = self.bot()
        text = self.ask(b, rest, member=member(USER, username='some-player'))
        for secret in ('some-player', USER, ITOKEN, 'bezgelor-discord', 'postgresql', 'bezgelor_production'):
            self.assertNotIn(secret, text)
        # every number in the reply is a count, a date or a percentage: no id-sized number
        for n in re.findall(r'\d[\d,]*', text):
            self.assertLess(len(n.replace(',', '')), 12, n)

    def test_results_are_cached_for_60_seconds_and_the_history_for_10_minutes(self):
        self.serve(self.week())
        clock = Clock()
        b, rest = self.bot(clock=clock, user_limit=(100, 60))
        self.ask(b, rest)
        self.assertEqual(len(self.calls()), 2)
        clock.t += 30
        self.ask(b, rest)
        self.assertEqual(len(self.calls()), 2)                           # both cached
        clock.t += 31
        self.ask(b, rest)
        self.assertEqual([('recent' if '-- bezgelor records: recent' in c['stdin'] else 'history')
                          for c in self.calls()], ['recent', 'history', 'recent'])
        clock.t += 600
        self.ask(b, rest)
        self.assertEqual(len(self.calls()), 5)                           # the history again after 10 minutes

    def test_a_failure_is_not_cached(self):
        self.serve(self.week())
        self.fail_db()
        b, rest = self.bot(user_limit=(10, 60))
        self.assertEqual(self.ask(b, rest), sb.RECORDS_UNAVAILABLE)
        os.remove(os.path.join(self.dir, 'exitcode'))
        self.assertIn('Logins', self.ask(b, rest))

    def test_records_costs_two_against_the_per_user_limit(self):
        self.serve(self.week())
        b, rest = self.bot(user_limit=(3, 60))
        self.ask(b, rest)
        self.assertEqual(b.handle(interaction('records')), 'limited')    # 2 + 2 > 3
        self.assertEqual(b.handle(interaction('status')), 'status')      # 2 + 1 = 3
        self.assertEqual(b.handle(interaction('status')), 'limited')

    def test_the_access_check_applies_and_nothing_is_queried_for_a_denied_user(self):
        self.serve(self.week())
        b, rest = self.bot()
        self.assertEqual(b.handle(interaction('records', member=member('4200', roles=['1']))), 'denied')
        cb = rest.calls('/callback')
        self.assertEqual(cb[0][3], {'type': 4, 'data': {'content': DENIED, 'flags': 64,
                                                        'allowed_mentions': {'parse': []}}})
        self.assertEqual(self.calls(), [])
        b, rest = self.bot(admin_user_ids=frozenset({'4300'}))
        self.assertEqual(b.handle(interaction('records', member=member('4300', roles=[]))), 'records')
        b, rest = self.bot()
        self.assertEqual(b.handle(interaction('records', member=member(OWNER_ID, roles=[]))), 'records')


INSTANCES = os.path.join(HERE, '..', '..', '..', 'apps', 'bezgelor_data', 'priv', 'data', 'instances')


def instance_bosses():
    """{world id: (kind, {boss creature ids})} from the instance data, by the rule BOSSES documents: encounters with
    role "boss" (Stormtalon's Lair has no roles: everything but its two "(optional, random)" minibosses)."""
    out = {}
    for name in sorted(os.listdir(INSTANCES)):
        if not name.endswith('.json'):
            continue
        with open(os.path.join(INSTANCES, name)) as f:
            d = json.load(f)
        for i in (d['instances'] if 'instances' in d and 'world_id' not in d else [d]):
            ids = set()
            for e in i.get('encounters') or []:
                if not (e.get('role') == 'boss' or (e.get('role') is None and '(optional' not in e.get('name', ''))):
                    continue
                c = e.get('creature_id')
                ids |= set(c.values()) if isinstance(c, dict) else {c} if isinstance(c, int) else set()
                ids |= {x['creature_id'] for x in e.get('creatures') or [] if isinstance(x.get('creature_id'), int)}
            out[i['world_id']] = (i.get('kind'), ids)
    return out


class BossTableTest(unittest.TestCase):
    """sb.BOSSES is a constant derived from the instance data: it must not rot when the data changes."""

    def test_every_world_and_creature_id_is_a_boss_of_that_instance_in_the_data(self):
        data = instance_bosses()
        groups = {'dungeon': {'dungeon'}, 'expedition': {'expedition', 'adventure'}, 'raid': {'raid'}}
        self.assertEqual(set(sb.BOSSES), set(groups))
        for group, rows in sb.BOSSES.items():
            for world, slug, ids in rows:
                self.assertIn(world, data, slug)
                kind, bosses = data[world]
                self.assertIn(kind, groups[group], slug)
                self.assertTrue(ids, slug)
                self.assertLessEqual(set(ids), bosses, slug)

    def test_every_boss_in_the_data_is_in_the_table(self):
        data = instance_bosses()
        listed = {(w, c) for rows in sb.BOSSES.values() for w, _s, ids in rows for c in ids}
        for world, (kind, bosses) in data.items():
            if kind in ('dungeon', 'expedition', 'adventure', 'raid'):
                self.assertLessEqual({(world, c) for c in bosses}, listed, world)

    def test_tutorials_world_bosses_and_ordinary_enemies_are_left_out(self):
        worlds = {w for rows in sb.BOSSES.values() for w, _s, _i in rows}
        self.assertNotIn(3460, worlds)                                      # the new player tutorial
        self.assertNotIn(51, worlds)                                        # open-world bosses
        fz = dict((w, i) for w, _s, i in sb.BOSSES['expedition'])[3180]
        self.assertNotIn(67518, fz)                                          # Fragment Zero's "Fighter"
        self.assertNotIn(67519, fz)                                          # and "Berserker"
        self.assertIn(67522, fz)                                             # Life-Overseer
        self.assertIn("(3180, '67522')", sb.RECENT_SQL)


class RecordsConfigTest(unittest.TestCase):
    def env_file(self, text):
        fd, path = tempfile.mkstemp()
        os.write(fd, text.encode())
        os.close(fd)
        os.chmod(path, 0o600)
        self.addCleanup(os.remove, path)
        return path

    BASE = f'DISCORD_BOT_TOKEN={TOKEN}\nDISCORD_GUILD_ID={GUILD}\n'

    def test_defaults_are_the_production_socket_database_and_role(self):
        cfg = sb.load_config(self.env_file(self.BASE))
        self.assertEqual((cfg.records_socket_dir, cfg.records_database, cfg.records_role, cfg.records_psql),
                         ('/var/run/postgresql', 'bezgelor_production', 'bezgelor-discord', 'psql'))

    def test_the_socket_dir_database_and_role_are_configurable(self):
        cfg = sb.load_config(self.env_file(self.BASE + 'BEZGELOR_RECORDS_SOCKET_DIR=/run/postgresql\n'
                                           'BEZGELOR_RECORDS_DATABASE=bezgelor_ptr\n'
                                           'BEZGELOR_RECORDS_ROLE=bezgelor-ptr-discord\n'
                                           'BEZGELOR_RECORDS_PSQL=/usr/bin/psql\n'))
        self.assertEqual((cfg.records_socket_dir, cfg.records_database, cfg.records_role, cfg.records_psql),
                         ('/run/postgresql', 'bezgelor_ptr', 'bezgelor-ptr-discord', '/usr/bin/psql'))

    def test_refuses_values_that_are_not_a_socket_dir_a_name_or_a_path(self):
        for line in ('BEZGELOR_RECORDS_SOCKET_DIR=127.0.0.1', 'BEZGELOR_RECORDS_SOCKET_DIR=/run/x y',
                     'BEZGELOR_RECORDS_DATABASE=db;drop', 'BEZGELOR_RECORDS_DATABASE=-c',
                     'BEZGELOR_RECORDS_ROLE=-W', 'BEZGELOR_RECORDS_ROLE=a b', 'BEZGELOR_RECORDS_PSQL=-c',
                     'BEZGELOR_RECORDS_PSQL=relative/psql'):
            with self.assertRaises(sb.ConfigError, msg=line):
                sb.load_config(self.env_file(self.BASE + line + '\n'))


class LogTest(unittest.TestCase):
    def test_the_token_and_names_never_reach_the_log(self):
        stream = io.StringIO()
        handler = logging.StreamHandler(stream)
        sb.LOG.addHandler(handler)
        old = sb.LOG.level
        sb.LOG.setLevel(logging.DEBUG)
        self.addCleanup(lambda: (sb.LOG.removeHandler(handler), sb.LOG.setLevel(old)))

        def handler1(ws, fake):
            hello(ws, interval=80)
            ws.recv_json()
            ready(ws, fake)
            ws.send_json({'op': 0, 't': 'INTERACTION_CREATE', 's': 2, 'd': interaction()})
            ws.drain(fake.stop, acks=False)

        def handler2(ws, fake):
            hello(ws)
            ws.recv_json()
            ws.close(4004)

        fake = FakeGateway([handler1, handler2])
        self.addCleanup(fake.shutdown)
        # Every REST call fails with a body that echoes the token, as an error page might.
        rest = FakeRest(fake.url, status=401, body=json.dumps({'message': f'bad token {TOKEN}'}).encode())
        h = FakeHealth()
        self.addCleanup(h.shutdown)
        bot = sb.Bot(config(health_url=h.url), rest, clock=Clock())
        worker = sb.Worker(bot)
        worker.start()
        self.addCleanup(worker.stop)
        gw = sb.Gateway(config(), rest, worker.submit, allow_insecure_loopback=True, backoff_base=0.01,
                        invalid_session_wait=(0.01, 0.02), on_ready=bot.set_application_id)
        with self.assertRaises(sb.FatalGateway):
            gw.run()
        self.assertTrue(wait_for(lambda: rest.calls('/callback')))
        worker.stop()
        bot.log_counts()
        text = stream.getvalue()
        self.assertIn('ready', text)
        self.assertNotIn(TOKEN, text)
        self.assertNotIn('some-player', text)
        self.assertNotIn(USER, text)
        self.assertNotIn(ITOKEN, text)                        # the interaction's token neither


# -- /rescue and /restore ----------------------------------------------------------------------------------------

ADMIN_TOKEN = 'admin-api-t0ken-' + 'x' * 24
GM = '4300'


class FakeAdmin:
    """The admin API: records each request and answers from `answers[path]` (status, body), or raises."""

    def __init__(self, answers=None, down=False):
        self.answers = answers or {}
        self.down = down
        self.requests = []

    def __call__(self, method, url, headers, body=None, timeout=10):
        self.requests.append((method, url, dict(headers), json.loads(body) if body else None))
        if self.down:
            raise ConnectionRefusedError()
        path = url.split('127.0.0.1:4004', 1)[1].split('?')[0]
        status, answer = self.answers.get(path, (404, {'ok': False, 'error': 'not_found'}))
        return status, {}, json.dumps(answer).encode()


def gm_interaction(name, options, uid=GM, roles=None):
    return interaction(name, member=member(uid, roles=roles or []),
                       data={'id': '7001', 'name': name, 'type': 1, 'options': options})


def opt(name, value, kind=3):
    return {'name': name, 'type': kind, 'value': value}


class GmCommandsTest(unittest.TestCase):
    def bot(self, admin=None, **cfg):
        values = dict(admin_api_token=ADMIN_TOKEN, gm_user_ids=frozenset({GM}), admin_user_ids=frozenset({USER}))
        values.update(cfg)
        rest = FakeRest()
        b = sb.Bot(config(**values), rest, clock=Clock())
        b.application_id = APP
        b.admin_http = admin if admin is not None else FakeAdmin()
        return b, rest

    def answer(self, rest):
        cb = rest.calls('/callback')
        self.assertEqual(len(cb), 1)
        body = cb[0][3]
        if body['type'] == 5:
            self.assertEqual(body['data']['flags'], 64)                     # ephemeral from the start
            edit = rest.calls('/messages/@original')[0][3]
            self.assertEqual(edit['allowed_mentions'], {'parse': []})
            return edit['content']
        self.assertEqual(body['data']['flags'], 64)
        return body['data']['content']

    def test_rescue_calls_the_admin_api_and_answers_from_its_answer(self):
        admin = FakeAdmin({'/admin/v1/rescue': (200, {'ok': True, 'character': 'Stuckling', 'character_id': 9,
                                                      'online': False, 'via': 'bind_point', 'world_id': 22})})
        b, rest = self.bot(admin)
        self.assertEqual(b.handle(gm_interaction('rescue', [opt('character', '  sTuCkLiNg '),
                                                            opt('reason', '@everyone fell under the map')])), 'rescue')
        [(method, url, headers, body)] = admin.requests
        self.assertEqual((method, url), ('POST', 'http://127.0.0.1:4004/admin/v1/rescue'))
        self.assertEqual(headers['Authorization'], f'Bearer {ADMIN_TOKEN}')
        self.assertEqual(body, {'character': 'sTuCkLiNg', 'reason': '@everyone fell under the map'})
        text = self.answer(rest)
        self.assertEqual(text, 'Stuckling: moved to their bind point, at their next login (offline).')
        self.assertNotIn('everyone', text)                                   # the caller's text is never echoed
        self.assertNotIn('sTuCk', text)
        for r in rest.requests:                                              # the admin token never goes to Discord
            self.assertNotIn(ADMIN_TOKEN, json.dumps(r))

    def test_only_the_gm_list_is_answered_not_roles_admins_or_the_owner(self):
        for uid, roles in ((USER, [CONTRIBUTOR]), (OWNER_ID, []), ('4400', [CONTRIBUTOR])):
            admin = FakeAdmin()
            b, rest = self.bot(admin)
            self.assertEqual(b.handle(gm_interaction('rescue', [opt('character', 'X')], uid=uid, roles=roles)),
                             'denied')
            self.assertEqual(self.answer(rest), sb.DENIED)
            self.assertEqual(admin.requests, [])

    def test_without_the_token_the_commands_do_not_exist(self):
        admin = FakeAdmin()
        b, rest = self.bot(admin, admin_api_token=None)
        self.assertIsNone(b.handle(gm_interaction('rescue', [opt('character', 'X')])))
        self.assertEqual(rest.requests, [])
        self.assertEqual(admin.requests, [])

    def test_refusals_are_fixed_words(self):
        cases = [
            ((404, {'ok': False, 'error': 'no_such_character'}), 'No character has that name.'),
            ((422, {'ok': False, 'error': 'dead'}), 'They are dead; they must wake first.'),
            ((422, {'ok': False, 'error': 'some_new_reason'}), 'Refused (some_new_reason).'),
            ((422, {'ok': False, 'error': '<@123> **x**'}), 'Refused.'),
            ((401, {'ok': False, 'error': 'unauthorized'}), sb.REFUSALS['unauthorized']),
            ((500, None), sb.GM_UNAVAILABLE),
        ]
        for answer, expected in cases:
            b, rest = self.bot(FakeAdmin({'/admin/v1/rescue': answer}))
            b.handle(gm_interaction('rescue', [opt('character', 'X')]))
            self.assertEqual(self.answer(rest), expected)
        b, rest = self.bot(FakeAdmin(down=True))
        b.handle(gm_interaction('rescue', [opt('character', 'X')]))
        self.assertEqual(self.answer(rest), sb.GM_UNAVAILABLE)

    def test_a_name_from_the_server_that_is_not_plain_text_is_not_shown(self):
        b, rest = self.bot(FakeAdmin({'/admin/v1/rescue': (200, {'ok': True, 'character': '<@&99> `x`',
                                                                 'online': True, 'via': 'capital'})}))
        b.handle(gm_interaction('rescue', [opt('character', 'X')]))
        self.assertEqual(self.answer(rest), "The character: moved to their faction's capital (no bind point), now.")

    def test_restore_item(self):
        admin = FakeAdmin({'/admin/v1/give-item': (200, {'ok': True, 'character': 'Lostit', 'item_id': 31,
                                                         'item': 'Illium Transmat Coordinates', 'count': 1})})
        b, rest = self.bot(admin)
        options = [{'type': 1, 'name': 'item', 'options': [opt('character', 'lostit'), opt('item_id', 31, 4)]}]
        self.assertEqual(b.handle(gm_interaction('restore', options)), 'restore')
        self.assertEqual(admin.requests[0][3], {'character': 'lostit', 'item_id': 31, 'count': 1, 'reason': ''})
        self.assertEqual(self.answer(rest),
                         'Lostit: mailed 1 × Illium Transmat Coordinates (item 31) from the Game Master.')

    def test_restore_mail_lists_without_subjects_then_restores_by_log_id(self):
        mails = [{'log_id': 77, 'event': 'expired_deleted', 'at': '2026-12-10T04:00:00Z',
                  'subject': 'secret plans <@1>', 'credits': 25000,
                  'items': [{'item_id': 5, 'item': 'Sword', 'count': 2}], 'restored': True},
                 {'log_id': 78, 'event': 'admin_deleted', 'at': '2026-12-11T04:00:00Z', 'subject': 'x',
                  'credits': 0, 'items': [], 'restored': False}]
        admin = FakeAdmin({'/admin/v1/removed-mail': (200, {'ok': True, 'character': 'Mailer', 'mails': mails}),
                           '/admin/v1/restore-mail': (200, {'ok': True, 'log_id': 77, 'character_id': 9})})
        b, rest = self.bot(admin)
        b.handle(gm_interaction('restore', [{'type': 1, 'name': 'mail', 'options': [opt('character', 'Mailer')]}]))
        self.assertIn('character=Mailer', admin.requests[0][1])
        text = self.answer(rest)
        self.assertIn('log 77 · 2026-12-10 · expired · 2 × Sword, 2 gold (restored before)', text)
        self.assertIn('log 78 · 2026-12-11 · deleted by an admin', text)
        self.assertNotIn('secret', text)

        b, rest = self.bot(admin)
        b.handle(gm_interaction('restore', [{'type': 1, 'name': 'mail', 'options': [
            opt('character', 'Mailer'), opt('log_id', 77, 4), opt('again', True, 5)]}]))
        self.assertEqual(admin.requests[-1][3], {'log_id': 77, 'again': True, 'reason': ''})
        self.assertEqual(self.answer(rest), 'Log 77: its contents were mailed again from the Game Master.')

    def test_gm_commands_cost_two(self):
        b, rest = self.bot(FakeAdmin({'/admin/v1/rescue': (200, {'ok': True})}))
        self.assertEqual(b.handle(gm_interaction('rescue', [opt('character', 'X')])), 'rescue')
        self.assertEqual(b.handle(gm_interaction('rescue', [opt('character', 'X')])), 'limited')

    def test_register_adds_them_only_with_the_token(self):
        for token, names in ((None, ['datacube', 'player-count', 'player-details', 'records', 'status']),
                             (ADMIN_TOKEN, ['datacube', 'player-count', 'player-details', 'records', 'rescue', 'restore', 'status'])):
            rest = FakeRest()
            with contextlib.redirect_stdout(io.StringIO()):
                sb.register(config(admin_api_token=token), rest)
            body = [r for r in rest.requests if r[0] == 'PUT'][0][3]
            self.assertEqual(sorted(c['name'] for c in body), names)
            for c in body:
                if c['name'] != 'datacube':                     # the one command open to everyone
                    self.assertEqual(c['default_member_permissions'], '0')

    def test_config(self):
        base = ConfigTest.BASE
        env = ConfigTest.env_file
        cfg = sb.load_config(env(None, base))
        self.assertIsNone(cfg.admin_api_token)
        self.assertEqual(cfg.admin_api_url, 'http://127.0.0.1:4004')
        cfg = sb.load_config(env(None, base + f'BEZGELOR_ADMIN_API_TOKEN={ADMIN_TOKEN}\nDISCORD_GM_USER_IDS={GM}\n'))
        self.assertEqual(cfg.gm_user_ids, frozenset({GM}))
        self.assertNotIn(ADMIN_TOKEN, repr(cfg))
        for bad in ('BEZGELOR_ADMIN_API_TOKEN=short\n', 'BEZGELOR_ADMIN_API_URL=https://example.com\n',
                    'BEZGELOR_ADMIN_API_URL=http://10.0.0.5:4004\n', 'DISCORD_GM_USER_IDS=me\n'):
            with self.assertRaises(sb.ConfigError):
                sb.load_config(env(None, base + bad))


if __name__ == '__main__':
    unittest.main()
