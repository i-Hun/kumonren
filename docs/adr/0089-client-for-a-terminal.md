# ADR-0089: A client for people in a terminal

Status: proposed 2026-12-25, together with its code.

## Context
A person wants to chat, follow a turn and answer it from a terminal or a script. A key for programs ([ADR-0065](0065-keys-for-programs.md)) answers no card, so a person needs a sign-in of their own there, also over SSH, where no browser runs beside the terminal.

## Decision
1. **`apps/cli` is a client of the public API and nothing else.** A test compares its operations with `docs/openapi.json`. `gleam run -- help` in `apps/cli` lists the commands and the exit codes.
2. **A person of a company signs in in any browser.** `/login/terminal` is the sign-in of the web UI, but the browser gets no cookie: it shows the value of a session cookie once, and the person pastes it into the client. So the client holds a browser session, with its form key, its ends after 30 idle minutes or ten hours and the check at the provider.
3. **Elsewhere the client takes a token:** the one of the local user, or a key. A script sets `KUMONREN_URL` and `KUMONREN_TOKEN`.
4. **The state comes from the conversation, the live text from the event stream,** so a part of the stream that arrives late hides nothing.
5. **A yes names what was seen:** the card and the digest of its call. Characters that could change what the terminal shows are written out.
6. **A person reads their own spend** at `GET /api/v1/spend`.

## Alternatives
- **The device grant (RFC 8628):** needs a page where a signed-in person confirms a code of the client, and a way to have the provider confirm a session that no browser holds. Somebody who is sent a code and confirms it signs in the sender. Here the secret is shown only to whoever signs in.
- **A redirect to the client (RFC 8252):** needs the browser on the computer of the client.
- **A token that lasts for months:** whoever copies it answers cards as long.

## Consequences
- After 30 minutes without a command the person signs in again.
- Somebody who is talked into sending the code to another person gives them their session. The page says so.
- The client is built from source or as an image; a release publishes none yet.
