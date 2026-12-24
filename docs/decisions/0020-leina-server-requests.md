# 0020 - The Leina server takes requests only

## Status

Accepted (2026-12-24), the owner's decision. Not built yet: "Serwer Leina" still shows "Work in
progress :)" everywhere. The server's side, its security and the order of work are in
MusicDatabase's `docs/decisions/0006-lite-sharing-server.md`, "First public use: requests only".

## Context

[ADR 0018](0018-sync-sources.md) left a place for a shared "Leina" server. People without a VPN to
the owner's MusicDatabase can today only send their requests as a `.zip` by hand
([ADR 0014](0014-github-database-and-request-packages.md)). The owner wants a small rented server
that takes the requests; MusicDatabase at home fetches them from it when asked to.

## Decision

- **Only `SyncFeature.requests`.** "Serwer Leina" starts working under Prośby do bazy danych. Baza
  danych, Biblioteka użytkownika and Raportowanie błędów keep "Work in progress :)": the catalog comes
  from GitHub, and playlists aren't sent there.
- **The same requests, the same way**: `PUT /inbox/<name>` with a token from `POST /login`
  (ADRs 0005, 0006). No new request format.
- **An account of its own**, separate from the private server's (`Account`): its own name, token and
  login. The owner makes it; the app can't register one. A token is only ever sent to the server
  that gave it.
- **The address and the certificate's fingerprint come with the build** (the git-ignored
  `tool/release.env`), so nobody types an address or compares a code. A build without them keeps
  "Work in progress :)". The fingerprint is trusted for this server only.
- **Off until the user logs in to it.** Then the switched-on sources are tried in the user's order
  and the first that takes a request ends it; the private server stays first by default.
- **A request's file is named after the account that sends it.** The server refuses another name
  (403), so a request made under the private server's account needs a new name before it goes here.
  How, without sending one request twice, is settled when it's built.
- **"Wyślij paczkę…" stays** as the way without any server.

## Consequences

- No permission applies to requests that come this way (MusicDatabase's rule): corrections wait for
  the owner's review and recording trims aren't taken, so the phone doesn't send trims there.
- When it's built: an entry in Prywatność i połączenia and in `PRIVACY.md` (what is sent, that a
  hosting company keeps the machine), `menu-map.md`, the texts and their translations, tests.
- The outbox takes one list of addresses with one token today (`Outbox.send`); it has to know each
  source's own token.
