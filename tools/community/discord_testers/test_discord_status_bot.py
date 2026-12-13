"""Unit tests for discord_status_bot.py, the /status, /player-count and /player-details bot.

    python3 -m unittest discover -s tools/community/discord_testers -p 'test_*.py'   (from the repository root)

Nothing here reaches Discord or a Bezgelor server. The gateway is a fake websocket server on 127.0.0.1 (`FakeGateway`,
speaking just enough of RFC 6455 and the gateway protocol), Discord's REST API is a fake HTTP layer (`FakeRest`) and the
health API is a small HTTP server on 127.0.0.1 (`FakeHealth`).
"""
import base64
import contextlib
import hashlib
import http.server
import importlib.util
import io
import json
import logging
import os
import socket
import stat
import struct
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
        self.assertFalse(data.get('flags', 0) & 64)                # not ephemeral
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
            self.assertEqual(set(data) - {'content', 'allowed_mentions', 'flags'}, set())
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
    def test_registers_exactly_two_guild_commands_without_options(self):
        rest = FakeRest()
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            sb.register(config(), rest)
        put = [r for r in rest.requests if r[0] == 'PUT']
        self.assertEqual(len(put), 1)
        method, url, headers, body = put[0]
        self.assertEqual(url, f'{sb.API}/applications/{APP}/guilds/{GUILD}/commands')
        self.assertEqual(headers['Authorization'], f'Bot {TOKEN}')
        self.assertEqual(sorted(c['name'] for c in body), ['player-count', 'player-details', 'status'])
        for c in body:
            self.assertEqual(c['type'], 1)
            self.assertNotIn('options', c)
            self.assertEqual(c['default_member_permissions'], '0')     # hidden by default; the bot still checks
        self.assertNotIn(TOKEN, out.getvalue())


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


if __name__ == '__main__':
    unittest.main()
