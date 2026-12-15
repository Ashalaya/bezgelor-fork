# botlink: a bot program to start from

`hunter.py` plays one or more bots over Bot Link: they hunt the nearest creatures of their level, loot and resurrect. It
is an example to read and change, one file of plain Python. The protocol is in
[docs/design/bot-link.md](../../docs/design/bot-link.md).

1. The server runs with `BOTS=on`, and your account has the role Bot User.
2. Make a token on the website: Settings, Bot Programs.
3. `BOTLINK_TOKEN=blt_... tools/botlink/hunter.py --bots 2 --minutes 30`

`--url wss://<the site>/botlink` reaches a server on another machine that allows it. The reasons a bot gives for what it
does are on the admin page Player Bots.
