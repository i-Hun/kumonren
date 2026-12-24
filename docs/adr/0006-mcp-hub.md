# ADR-0006: MCP hub: agentgateway plus our catalog and vault

Status: accepted by the owner 2026-12-23, proposed 2026-12; amended 2026-12-20 and 2026-12-23 (protocol revision, decision channel, `cowboy`). Built: token, decision channel, catalog ([#61](https://github.com/i-Hun/kumoren/issues/61)).

## Context
Hundreds of tools, many destructive; full schemas flood the context.

## Decision
- agentgateway (Apache-2.0) handles MCP transports, checks hub JWTs, enforces hub decisions; no own policy ([§9.9](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).
- Ours: catalog (in the [registry](0016-registry-in-hub-postgres.md)), vault as the only home of tool credentials, tool profiles, `search → describe → call`, destructive tools hidden by default, approvals.
- Revoked grant or unreachable hub: no discovery, materialization or send.
- External MCP clients: static IdP client or PAT in v1; no DCR.
- Bounded previews to the model; a retry never revives consumed consent ([ADR-0034](0034-approval-card-and-scopes.md)).

### Protocol revision
We speak MCP [2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/changelog). It has no `initialize` and no session: each request carries its version and its token. So "one connection per turn" is replaced:

- The right belongs to the request. The hub decides on each one by its token; a connection proves nothing and turns may share it.
- `statefulMode: stateless`. A server that knows only 2025-11-25 is called with that version. The gateway then opens a new session for each call, so turns never share one. In stateful mode the token of one turn worked in the session of another.
- A client may repeat a request after a broken stream. Ours does not ([ADR-0051](0051-held-call-continues-once.md)).

### Decision channel
agentgateway asks the hub through its gRPC service `ExtMcp` (`mcpGuardrails`, processor `remote`) over mutual TLS. Its configuration must have:

- `failureMode: failClosed`, `methods: {"*": full}`, and a time limit longer than the hub's own. Without one it is 10 seconds.
- An `authorization` rule that lists the allowed `mcp-method` values. `completion/complete` and resource subscriptions are never asked about, so without the rule they pass.
- A rule for the path `/mcp`: `/sse` keeps sessions and does not compare that header with the body.
- `backends` named by address: a reload can swap inline ones.
- No `retry`. Failed calls were not repeated even with it, but a condition that matched an answer sent one call three times.
- The token as `metadata` from `jwt.rawToken.unredacted()`: the gateway removes it from the request, so the receiver never gets it.

The hub returns the receiver's key as a header with its yes. A question to a person is a no with a reason, not a slow answer.

## Checked
agentgateway 1.8.1 (`b22a72a`, release binary) between a test client, a decision server and a receiver that counts calls, with this configuration, on 23 December 2026 (path rule: 24 December). For every refusal the guard was also switched off, and then the call was sent.

| Case | Calls sent |
|---|---|
| Yes over mutual TLS; the hub sees tool, arguments, token | 1 |
| No, late, broken or no answer | 0 |
| Hub certificate of another CA, another name, or expired | 0 |
| Gateway without a certificate, or with one of another CA | 0 |
| Receiver answers 503 or drops the connection | 1 |
| Hub fails when it gets the result | 1 |

The last case and "no answer" give the client the same error, so only the hub's record tells whether a call was sent. The hub gets results but no errors of the receiver.

Not checked: the container image, Kubernetes configuration, load.

## Before the first code
agentgateway needs two things:

1. **A gRPC server with TLS in the hub: `cowboy`** (the owner's choice, 2026-12-23). Version 2.23.0 took the calls over mutual TLS. `grpcbox` stays our client for OpenShell; its server lacks ALPN, which the gateway needs. Plain h2c between machines is not an option.
2. **A token the gateway can check.** Built: a JWT signed with Ed25519, public keys at `/.well-known/jwks.json` of the hub. The gateway must require the issuer `kumoren` and the audience `kumoren.turn`, and read the keys over TLS: whoever changes them can sign. It accepts a token a minute longer than the hub.

## Alternatives
- **`roadrunner`**. Its gRPC worked, but only 0.17.0-rc.1 has it.
- **`ewe`**, in Gleam. No gRPC. It worked through the gateway's HTTP protocol `extAuthz`, which does not give the hub the result.
- **A script for this check in CI.** It tests a stand-in. The scenario of [#61](https://github.com/i-Hun/kumoren/issues/61) repeats the table with the real hub.

## Consequences
- A second process with per-release config; revisit when Gleam MCP libraries mature.
