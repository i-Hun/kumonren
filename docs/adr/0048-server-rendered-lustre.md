# ADR-0048: The hub renders HTML with Lustre

Status: accepted 2026-12-22. Supersedes [ADR-0036](0036-web-ui-vue-nuxt-pinia.md).

## Context
The first browser workflow compares two reports. A separate SPA would require a
second language, build and release for a form and a read-only result. We want
one repository and one toolchain ([ADR-0040](0040-one-repository-gleam-only.md)).

## Decision
Use [Lustre](https://hex.pm/packages/lustre) (MIT) on the server for typed
HTML with escaped text. Wisp handles ordinary forms. Browser routes call the
same hub operations as the API, not an HTTP client inside the hub. Workspace
views belong to this UI too. This replaces the SPA wording of CR-10 and the
stack restriction in CR-12 of the [signed G0 register](../acceptance/g0/contract-register.yaml);
the register remains a record of that review.

A person signs in once, not into each API call from the browser. Give a new
HttpOnly, SameSite=Lax cookie and its form key at every sign-in. Reject
sessions that are over and mutations without the matching form key. Sessions
live in the database ([ADR-0022](0022-background-start-check-and-revocation.md)).
Use HTTPS outside loopback.
Pages allow no scripts or external resources and must not be cached.

## Consequences
One language and toolchain, but fewer ready-made components than Vue/Nuxt UI.
We will have to build tables and the board ourselves. Reloading replaces live
updates for now. For live screens try Lustre server components first, with the
client supplied by the package. No client script ships in this slice.
