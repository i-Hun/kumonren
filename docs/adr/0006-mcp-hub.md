# ADR-0006: MCP hub: agentgateway plus our catalog and vault

Status: accepted by the owner 2026-12-23, amended until 2026-12-24. Built: token, decision channel, catalog, vault, calls ([#61](https://github.com/i-Hun/kumoren/issues/61)).

## Context
Hundreds of tools, many destructive; full schemas flood the context.

## Decision
- agentgateway (Apache-2.0) handles MCP transports, checks hub JWTs, enforces hub decisions; no own policy ([§9.9](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).
- Ours: catalog (in the [registry](0016-registry-in-hub-postgres.md)), vault as the only home of tool credentials, tool profiles, `search → describe → call`, destructive tools hidden by default, approvals.
- Revoked grant or unreachable hub: no discovery, materialization or send.
- External MCP clients: static IdP client or PAT in v1; no DCR.
- The model sees what a tool's `output_schema` names, cut at 20 KB; a retry never revives consumed consent ([ADR-0034](0034-approval-card-and-scopes.md)).

### Protocol revision
We speak MCP [2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/changelog). It has no `initialize` and no session: each request carries its version and its token.

- The right belongs to the request. The hub decides on each one by its token; turns may share a connection.
- `statefulMode: stateless`. A server that knows only 2025-11-25 is called with that version. The gateway then opens a new session for each call, so turns never share one. In stateful mode the token of one turn worked in the session of another.
- Our client repeats no request after a broken stream ([ADR-0051](0051-held-call-continues-once.md)).

### Decision channel
agentgateway asks the hub through its gRPC service `ExtMcp` (`mcpGuardrails`, processor `remote`) over mutual TLS. Its configuration must have:

- `failureMode: failClosed`, `methods: {"*": full}`, and a time limit longer than the hub's own. Without one it is 10 seconds.
- An `authorization` rule that lists the allowed `mcp-method` values. `completion/complete` and resource subscriptions are never asked about, so without the rule they pass.
- A rule for the path `/mcp`: `/sse` keeps sessions and does not compare that header with the body.
- `backends` named by address: a reload can swap inline ones.
- No `retry`: it repeated no failed call, but a condition that matched an answer sent one call three times.
- As `metadata`: server addresses (`routes`) and the token from `jwt.rawToken.unredacted()`: the receiver never gets the token.

The hub returns the receiver's key as a header with its yes. The gateway greets a 2025-11-25 server before asking, so that key comes with the hub's call, marked with its address: the gateway passes it nowhere else. That hop is plain HTTP, so its network is for these two alone. A question to a person is a no with a reason, not a slow answer.

### A call
The model has three tools: find, describe and call, and a fourth for [a list of calls](0060-calls-from-a-file.md). The hub is the client of the gateway. When the gateway asks, one transaction uses up the person's yes and writes the send record, then the hub says yes. A yes still there after the call is used up too, so a late question gets a no. A call that needs no person gets its record first. So each is sent at most once.

## Checked
agentgateway 1.8.1 (`b22a72a`, release binary) between a test client, a decision server and a receiver that counts calls, with this configuration, 23 December 2026 (path rule: 24 December). Without its guard each was sent.

| Case | Calls sent |
|---|---|
| Yes over mutual TLS; the hub sees tool, arguments, token | 1 |
| No, late, broken or no answer | 0 |
| Hub certificate of another CA, another name, or expired | 0 |
| Gateway without a certificate, or with one of another CA | 0 |
| Receiver answers 503 or drops it | 1 |
| Hub fails when it gets the result | 1 |

To the client the last case looks like "no answer": only the hub's record tells.

`test/scenarios/mcp_hub` repeats it with the real images. Not checked: Kubernetes, load.

## What the gateway needs from the hub
1. **A gRPC server with TLS: `cowboy`** (owner's choice). `grpcbox` stays our client for OpenShell; its server lacks ALPN.
2. **A token it can check:** a JWT signed with Ed25519. The gateway requires the issuer `kumoren` and the audience `kumoren.turn`; whoever changes its copy of the public keys can sign. It accepts a token a minute longer than the hub.

## Alternatives
- **`roadrunner`**. Its gRPC worked, but only 0.17.0-rc.1 has it.
- **`ewe`** has no gRPC; `extAuthz` over HTTP gives the hub no result.

## Consequences
- A second process with per-release config; revisit when Gleam MCP libraries mature.
