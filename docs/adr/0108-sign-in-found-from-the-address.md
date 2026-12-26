# ADR-0108: The sign-in of a server is found from its address

Status: proposed 2026-12-26, together with its code. Needed by [#453](https://github.com/i-Hun/kumonren/issues/453). Builds on [ADR-0063](0063-keys-of-persons.md) and [ADR-0107](0107-mcp-servers-in-the-web.md), and takes up what ADR-0063 left for later.

## Context
For a server with personal keys an operator writes two addresses of its provider, a client ID and a scope, and makes that client there by hand. MCP says how a client finds them by itself. A server that wants a sign-in also gives no tools without one, so there is nothing to choose from before somebody has signed in.

## Decision
- **When:** an administrator reads the tools of a new server on **Tool servers**, gives no key and no client, and the server turns the hub away.
- **Finding:** the server names its metadata, or has it at a well-known address (RFC 9728); that names the provider; the provider describes itself (RFC 8414 or OpenID Connect Discovery). Nothing knows about one product.
- **Checks:** the server metadata has to be of this server, the provider has to call itself by the name that led there, its addresses have to be plain HTTPS, and it has to take PKCE with S256. The hub follows no redirect.
- **Registration:** the hub registers a client without a secret (RFC 7591) with the callback of this server.
- **Scope:** what the server asks for, else all that it lists, and `offline_access` where the provider offers it, so that keys renew.
- **Reading the tools:** the administrator signs in with their own account. The key reads the tools once and is not kept, neither is a refresh token. What the way needs stays in two cookies of this browser for ten minutes, so no table holds a half-added server. `iss` in the way back is checked (RFC 9207).
- **After:** the text holds the same fields as a written one. People connect, and keys renew, as in ADR-0063 and ADR-0075. The administrator connects their own account like anybody.

## Alternatives
- **Client ID Metadata Documents**, which MCP now prefers to registration: the provider fetches a document from the hub, so the hub has to be reachable from there. Ours often stands inside a company. It can be added before registration.
- **Keep the key of the administrator** as their connection: a key for a server that is not published, and maybe never is.
- **A table for servers that are being added:** more to delete, restore and reseal for a step of a minute.
- **Guess the provider without server metadata** (MCP of 2025-03-26): the hub would register at an address that the server never named.

## Consequences
- Each reading of a server that asks for a sign-in registers a client at its provider, also when the server is not added. The action log says so.
- A provider that registers nobody, or gives only clients with a secret, needs a client made by hand, as before. GitHub is one. Keycloak allows it only when its operator lets anonymous clients register.
- The command `server` cannot sign in: it takes a key or a written client, as before.
- A server that later names another provider keeps the old one in its text, until it is read and published again.
- The hub asks addresses that a server and its provider name. Only an administrator starts that, and only HTTPS names are taken, not numbers.
