# ADR-0063: A person connects their account at an MCP server

Status: accepted by the owner 2026-12-24. Since [ADR-0075](0075-one-sign-in-connects-every-account.md) a sign-in presses the button.

## Context
With one key for everybody an agent sees what the key sees, not what the person may see, and a change carries no name. GitLab, Atlassian and others let each person allow an MCP client through OAuth.

## Decision
- The published text of a server says whose key it takes: `"key": "shared"`, or the OAuth client with which each person signs in (`authorization_endpoint`, `token_endpoint`, `client_id`, `scope`).
- The person presses "Connect", allows Kumonren at the provider and comes back. Nobody copies a key.
- The flow is the one of MCP: authorization code, PKCE with S256, `resource`. The client is registered beforehand and has no secret (where a provider gives no other, see [ADR-0088](0088-servers-as-they-are.md)), with `https://HUB/connections/callback/SERVER` as its address. MCP names this way first. An address for each server keeps one provider from getting a code of another.
- Both addresses of a provider need HTTPS. The attempt lives in a signed cookie for ten minutes. `state` is computed from its secret, the person and all addresses of the server, so another browser, another person or a changed text ends it.
- The vault holds one encrypted grant for a server and a person: access token, refresh token and the place that gave them. A refresh token goes only there, whatever the text says later.
- Before a call the hub renews a token with less than two minutes left. A refresh token works once, so one call asks and the others wait; no transaction is open meanwhile.
- The key is that of whoever asked for the turn, also with the agent of a team. Without one the call stops, nobody is asked for a yes, and the shared key never takes its place. A list of calls ([ADR-0060](0060-calls-from-a-file.md)) stops as a whole, before the person is asked about it.
- Disabling a person deletes their grants, a restore deletes all.
- The secret of the vault can be changed. Give the hub the new one as `KUMONREN_MCP_SECRET` and the last as `KUMONREN_MCP_SECRET_PREVIOUS`, which only opens. Restart it, run `server reseal`, remove the previous one once the command says that nothing needs it, and restart again. Each key is replaced on its own, so an interrupted run is repeated; a key in renewal waits for the next run. The sessions of Airflow that the hub itself seals with this secret open under the previous one too, and `server reseal` seals their tokens again.

## Alternatives
- **A pasted key:** works with more servers, but people make, copy and renew it by hand, and it often may do more than MCP needs.
- **The token of the company's sign-in:** neither GitLab nor Atlassian takes it at its MCP server.
- **Finding the provider and registering by itself** (RFC 9728, 8414, 7591): less to write into the text. It needs more requests to addresses that a server chooses, and an administrator can switch it off. It may come later and fill in the same fields.

## Consequences
- Whoever runs Kumonren creates one client for each server and sets `KUMONREN_PUBLIC_URL`. At GitLab that is an application with the scope `mcp`, not confidential. Atlassian lets only listed domains come back.
- Taking an account back in Kumonren deletes our copy; the provider keeps its own list.
- When a provider ends a grant early, the server refuses the call, and the person connects again. So it is when the database is lost between the answer of the provider and the new grant.
