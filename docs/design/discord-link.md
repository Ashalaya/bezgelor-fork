# Discord account linking

Linking a Discord account to a Bezgelor account on the website, so staff can tell that a request
sent on Discord (a character rename, a name fix) comes from the account's owner. Issue #2048; it
builds on #24. The player's guide is [Linking your Discord account](../players/linking-discord.md).

## Rename requests: the staff procedure

1. Ask the player to link their account: "Link your account on the website's account settings page,
   then ping me."
2. In Discord, right-click the member and choose **Copy User ID** (Developer Mode must be on in
   Discord's settings, under Advanced). Match on this number only: display names change and can be
   copied.
3. In the admin panel, open **Users**, search by **Discord User ID** and paste the number. The page
   shows the linked account and its characters. No result: the requester is not linked; take no
   action.
4. The character must be in that list. A character on any other account gets no action, whoever
   asks.
5. Open the character, choose **Rename**, enter the new name and paste the requester's Discord user id
   in **Requested on Discord by**. The rename is refused if that id is not the Discord account linked
   to the character's account. The audit log entry (`character.rename`) records it as
   `requested_by_discord_id`.

A link is enough for renames and other cosmetic fixes. It does not prove that the person holds the
account's email or that the Discord account is not compromised, so password resets, email changes,
ban appeals and ownership questions keep their existing checks.

## What a link proves

The link is the OAuth2 authorization-code flow with the scope `identify`. The browser that starts it
is signed in to the Bezgelor account and has just given the password (or a two-factor code); the
same browser then authorizes Discord user N. So account and Discord user N are held by one person.

## How it works

* **Start.** On the settings page (`BezgelorPortalWeb.SettingsLive`) the player chooses Link Discord
  and gives the password, or an authenticator code when two-step verification is on (the signed-in
  pages' attempt limits apply). The page signs a 60-second token for the account and the session's
  epoch and posts it to `POST /settings/discord/link` (`BezgelorPortalWeb.DiscordLinkController`).
* **To Discord.** The controller makes a random `state` and a PKCE verifier (32 random bytes each),
  keeps them in the session, encrypted and bound to the account, for 10 minutes, and redirects to
  Discord's authorization page with `response_type=code`, `scope=identify`, `state`,
  `redirect_uri`, `code_challenge` (S256) and `prompt=consent`.
* **Back.** `GET /settings/discord/callback` takes the session's entry out (one use). It refuses a
  missing, expired or other account's entry and a `state` that does not match, before any call to
  Discord. Then `BezgelorPortal.Discord` exchanges the code at the token endpoint (form encoded,
  HTTP Basic client authentication, the `code_verifier`), reads `GET /users/@me` with the token, and
  revokes the token. No token is stored.
* **Store.** `BezgelorDb.Accounts.link_discord/3` stores `discord_id` (the numeric user id, a string),
  `discord_username` (the username at link time) and `discord_linked_at`, and writes an
  `account.discord_link` audit row with the id. A unique index (`accounts_discord_id_unique_index`)
  holds one account per Discord user; a second account is refused with a clear message.
* **Unlink.** The same password or code step, then `Accounts.unlink_discord/2`, which writes an
  `account.discord_unlink` audit row with the id.
* **Cooldown.** For 72 hours after an unlink, the account can link only the same Discord user, and that
  Discord user only the same account (`Accounts.discord_relink_cooldown_seconds/0`, read from the
  unlink audit rows), so a link cannot be moved while staff answer a request made under it.
* **Role opt-out.** `accounts.discord_badge_hidden` (false by default) is the player's choice to hide
  the Linked role the community bot gives.

Discord's documentation for the endpoints used: the OAuth2 page
(https://docs.discord.com/developers/topics/oauth2: the authorization, token and revocation URLs,
the `state` guidance, form-encoded token requests, Basic client authentication), the user resource
(https://docs.discord.com/developers/resources/user: `GET /users/@me`, the `identify` scope, the user
object) and the API reference (https://docs.discord.com/developers/reference: snowflakes are sent as
strings, the API version in the path). Discord's authorization server metadata
(https://discord.com/.well-known/oauth-authorization-server) lists `S256` as its PKCE method.

## Admin pages

* The user page and the character page show the link: the Discord user id, the username at link time,
  the date, or "Not linked".
* The user search has **Discord User ID**: the linked account and its characters (`users.view`, the
  permission of the user pages).
* A rename can carry the requester's Discord user id (above).
* **Remove link** on the user page (`users.reset_2fa`, the other identity reset) removes an account's
  link, a closed account's included. A closed account keeps its link, so this is how a player who
  closed an account and opened a new one links the same Discord user again. Verify the owner first,
  as for a 2FA reset. It is audited as `user.discord_unlink` under the staff account and starts no
  cooldown: the Discord user can link the new account at once.

## Setup

The link uses the community bot's existing Discord application (the one the tester sync and status
bot run under), not a new one. The owner, in the Discord Developer Portal, on that application's
OAuth2 page:

1. copies the client id and resets or copies the client secret;
2. adds `https://<website host>/settings/discord/callback` under **Redirects** (the website's own host,
   `PHX_HOST`).

Then `DISCORD_CLIENT_ID` and `DISCORD_CLIENT_SECRET` go in the instance's environment file. The
website gets only these two, never the bot token. Unset, the settings page has no Discord section and
the link routes answer 404. One without the other stops the server at start.
