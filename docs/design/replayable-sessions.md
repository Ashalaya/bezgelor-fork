# Replayable sessions and local dev tools

Three ideas taken from Genesis Prime, a WildStar server written in Gleam by Jim Daily, and what each would
mean for Bezgelor:

1. a session's time and I/O as explicit inputs, so a recorded session can be played again;
2. a wire-recording format written as a specification, so a capture from one server can be replayed against
   another;
3. a loopback-only gate for any development tool that serves HTTP.

None of this changes what a player sees. The first two are test infrastructure; the third is a rule for tools
that do not exist yet.

## 1. Time and I/O as inputs

### The idea

In Genesis every process is a pure function `step(state, input) -> {state, effects}` and a thin shell around
it. The shell turns everything that reaches the process into an input: bytes from the socket, a timer firing,
a message from another process, the answer to a request, the socket closing. Each input carries the clock
reading it was taken with. The function never reads a clock, starts a timer or draws a random number itself;
it returns effects (write these bytes, start this timer, ask that process) and the shell carries them out. A
seed in the session's header is the source of every random value.

Because the inputs are the whole of what the process saw, a recording of them is a complete description of the
session. Replaying it through the real code gives the same writes, byte for byte. A changed write is a changed
behaviour, found without anyone writing an assertion about it.

### Where Bezgelor stands

Bezgelor's processes are ordinary GenServers. The connection process (`BezgelorProtocol.Connection`), the zone
instances and the managers in `bezgelor_world` read the clock (`System.monotonic_time/1`,
`DateTime.utc_now/0`), draw random numbers (`:rand`) and start timers (`Process.send_after/3`) where they
need them: more than 200 library modules do at least one of these. A zone ticks in real time and sends its
creatures' movement to every viewer as it goes. Two runs of the same session therefore differ in timestamps,
in the order in which a zone's messages and the connection's own replies interleave, and in anything drawn at
random.

The one seam today is test-only: `BezgelorCore.TimeScale` shortens respawn delays in a test build. Nothing
else can be fed in from outside.

### The stages

Porting the step design wholesale would mean rewriting the connection and every zone. The plan is to take it in
stages, each useful on its own, and to stop at any stage that does not pay for itself.

* **Stage 1: message replay with masks (test only).** `BezgelorWorld.TestClient` can record a session as
  JSON lines (section 2). A replay connects a new client to a real world listener, sends the recorded client
  messages in their order, and compares the server's replies with the recorded ones after masking the fields
  that legitimately differ between runs (timestamps, ids made at run time). Messages another process sends
  (the social and challenge updates at world entry race the connection's own replies) are compared in their
  own order but not by their place among the others, and the streams whose content depends on timing (other
  units' creation, movement and removal) can be left out. The recording and its replay must start from the
  same state: the test plays the session once unrecorded first (a first login changes the character), and
  clears what a session itself changes before each run (the time the character last logged out). It does not
  promise byte equality, and it needs no change to the connection process. Its value is a regression check over everything the server said in a
  scenario, not only what a test author thought to assert.
* **Stage 2: a clock and seed seam in the connection.** A `Clock` behaviour (monotonic and wall time), a seeded
  random source per connection and one wrapper for the connection's timers, replacing the direct calls in
  `BezgelorProtocol.Connection` and the handlers it runs (`BezgelorCore.EntityClock`, which stamps entity
  creation, is a natural first user). In a test build the clock readings and the seed are
  recorded as inputs and fed back on replay. The connection's own replies then replay byte for byte, and the
  masks for its timestamps can go. A server-side tap in the connection, off unless a setting turns it on, would
  record real client sessions in the same format (with the same secret rules, section 2).
* **Stage 3: zones.** A zone instance is the hard part: its tick, its creature AI and its broadcasts to many
  connections. Only worth starting if stage 2 shows that byte-exact replay finds regressions that stage 1
  misses.

## 2. The wire-recording format

The format is written down here so that a capture from one server can be read, and ideally replayed, by
another. Genesis's own format (its `platform/recording/wire_recording` module) is the starting point; the
differences are noted below each rule.

### Layout

A recording is one UTF-8 file of JSON lines, one file per connection. The first line is the header; every
other line is an event, in the order the recorder saw it.

```text
header   {"format":1,"kind":"bezgelor-wire","server":"world","client_build":16042,"scenario":"..."}
message  {"seq":2,"at_ms":4,"from":"client","opcode":1423,"name":"client_hello_realm","redacted":"credentials"}
message  {"seq":3,"at_ms":9,"from":"client","opcode":2016,"name":"client_character_list","hex":""}
message  {"seq":9,"at_ms":60,"from":"server","opcode":279,"name":"server_character_list","hex":"..."}
reply    {"seq":48,"at_ms":180,"from":"client","opcode":1589,"name":"server0635","hex":"...","auto":true}
end      {"seq":96,"at_ms":1290,"closed":"client"}
```

* **Header.** `format` is the version of this layout; a reader refuses any other. `kind` names the dialect.
  `server` is `auth`, `realm` or `world`. `client_build` is the client build the session was played for.
  `scenario` is free text: what was played and from which fixture.
* **Message.** `seq` counts from 1 across the whole file. `at_ms` is milliseconds since the recording started,
  for reading only: a replay never sleeps to match it. `from` is `client` or `server`. `opcode` is the message
  id as a number, which is the key two projects share (their names differ); `name` is the recording project's
  name for it. `hex` is the message body in lower-case hex, after the encryption wrapper has been removed and
  without the opcode.
* **Automatic replies.** A client message the recording client sends on its own in answer to a server message
  (as the real client answers ServerMovementControl) carries `"auto":true`. A replay does not send it: its own
  client answers again.
* **End.** The last line names the side that closed the connection, `client` or `server`. A file without it
  was cut short.

### Messages, not frames

Bezgelor records the messages inside the encryption wrapper, not the bytes on the socket. The world
connection encrypts every message with a key derived from the session key, so the socket bytes are useless
without the key, and the key must never be written down. Genesis records the socket bytes themselves and can
replay them because its seed fixes the keys (the session key and the login exchange's random values are drawn
from it). That also means such a recording, with its seed, can be decrypted by anyone who has it: right for a
test fixture, wrong for a session that matters. A shared format can carry both layers; the message layer is
the one two servers with different keys can exchange.

### Secrets are never recorded

A recording must be safe to attach to a bug report or commit to a public repository. So:

* A message that carries credentials is written without its body, with `"redacted"` saying why. On the world
  connection that is ClientHelloRealm (account id, session key, email). On the auth and realm connections it
  will be the whole login exchange (login names, the SRP values, game tokens). A replay sends its own
  credentials in its place.
* The recorder refuses to write any line in which a secret it was given (the session key, the email address)
  appears in the body, in any of the encodings the protocol uses. A bug in the redaction list then fails the
  test instead of leaking a key.
* Encryption keys, password verifiers and salts are never written in any form, and recordings of real players
  are never committed. Recordings committed to the repository are made from test fixtures.

### Comparing a replay

The masks and the left-out streams belong to the replay, not to the recording: the file only says what
happened. A replay names, per message, either the bit ranges to blank before comparing (a timestamp at a fixed
place) or the whole body (compare the message id only); the message ids compared only in their own order (sent
by another process); and the message ids whose stream is not compared at all. Bit 0 is the lowest bit of the
first byte of the body, the order in which the client reads its fields.
Every mask is a weakening of the check, so each one is listed in the test with the reason it is needed, and a
replay is shown to fail on a planted change before it is trusted.

### Differences from Genesis's format

| Genesis | Bezgelor | Note |
|---|---|---|
| `sequence` | `seq` | Same meaning: one counter, the order the events happened in. |
| input `"in":"read"` with the socket bytes | `"from":"client"` with the message body | Different layer, see above. |
| write `"out"` | `"from":"server"` | Same. |
| `monotonic_ms` and `filetime` on every input | `at_ms`, informational only | Genesis feeds the time back on replay; Bezgelor will at stage 2. |
| `seed`, `accept_ordinal`, `tables_digest` in the header | not yet | Needed only for byte-exact replay. |
| `timer_fired`, `answered`, `woken` and other inputs | not recorded | Stage 2 would add the connection's timers. |
| `"closed":"client"` or `"server"` | the same | |

Settling one format for both projects is a question for both maintainers. The message layer with the opcode as
the shared key is the proposal.

## 3. A loopback-only gate for development tools

Bezgelor has no development tool that serves HTTP today. The portal is a public site with accounts, roles and
permissions, and is not covered here. A tool added later for development only (a live map, a replay viewer, a
status dashboard) follows these rules, taken from the gate in front of Genesis's operations dashboard:

* **Listen on `127.0.0.1` only.** Never `0.0.0.0`, and not `localhost`, which a hosts file or resolver can point
  elsewhere.
* **Check `Host` exactly.** Answer only requests whose `Host` header is `127.0.0.1:<port>`. A page that rebinds
  its own domain name to 127.0.0.1 (DNS rebinding) sends its own host name and is refused.
* **A key in the path, not a cookie.** Each start makes a random key (32 bytes from `:crypto.strong_rand_bytes/1`,
  URL-safe base64) and serves everything under `/k/<key>/`. A browser sends cookies for 127.0.0.1 to every port,
  so another program's page on another port would receive a cookie; it cannot guess a path. Compare the key with
  `Plug.Crypto.secure_compare/2`.
* **Check `Origin` on websocket upgrades.** It must be exactly `http://127.0.0.1:<port>`. A browser sets it and a
  page's script cannot change it, so another site open in the same browser cannot open the socket.
* **Headers on every response.** `Cache-Control: no-store`, `Referrer-Policy: no-referrer` (the key is in the
  URL) and `Content-Security-Policy: frame-ancestors 'none'`.
* **Hand the URL over privately.** Write the entry URL to a file only its owner can read (mode 0600, in a 0700
  directory under the state directory, for example `~/.local/state/bezgelor/`) and print where it is, not the
  key itself, so it does not land in shared logs.
* **Never in a release.** The tool starts only in development, never from a release build or a deploy script.

A test for such a tool checks each refusal: a wrong `Host`, a missing or wrong key, a websocket upgrade from
another origin, and the headers on an allowed response.
