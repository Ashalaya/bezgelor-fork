# BezgelorBots

The server's half of player bots: Bot Link, the WebSocket that bot programs sign in to, and the bodies their bots play
with. Off unless `config :bezgelor_bots, enabled: true` (`BOTS=on` in a release).

* The protocol, the settings and how to add to them: [docs/design/bot-link.md](../../docs/design/bot-link.md)
* Why it is built so: [the specification](../../docs/plans/2026-12-14-player-bots-spec.md)
* A program to start from: [tools/botlink](../../tools/botlink/README.md)
