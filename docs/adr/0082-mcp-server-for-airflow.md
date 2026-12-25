# ADR-0082: Our own MCP server for Airflow

Status: proposed 2026-12-25. The owner decided that Airflow itself must not change and that the server is ours.

## Context
Agents work in Airflow as the person who asks ([ADR-0063](0063-keys-of-persons.md)), after one sign-in at the company's provider ([ADR-0075](0075-one-sign-in-connects-every-account.md)). Airflow has no MCP server and is no OAuth provider, and its API takes no token of Keycloak. It takes the session of a person who signed in to its pages.

## Decision
- `apps/airflow_mcp` is a separate application: an MCP server over the API of Airflow 2 or 3. The hub knows it as any other MCP server, and nothing else in Kumoren knows about Airflow.
- The proxy in front of Airflow sends the path `/kumoren/` to it. So the browser brings the cookies of Airflow there. Airflow gets no plugin, no setting and no user.
- To the hub it is an OAuth provider with `/kumoren/authorize` and `/kumoren/token`. Whoever has no session in Airflow goes to the sign-in of Airflow first and comes back. With Keycloak this shows no page.
- The key of a person is their session in Airflow, sealed with AES-256-GCM. The server keeps nothing, and the hub keeps the key in its vault. The key for a call holds for an hour, with `KeycloakAuthManager` for ten minutes. Then the hub asks for the next one, and gets it while Airflow knows the session.
- Codes go only to `KUMOREN_PUBLIC_URL/connections/callback/`, hold for a minute and need PKCE with S256.
- Airflow decides about every call: its roles hold, and its log names the person.
- Nine tools: DAGs, runs, tasks, logs, import errors, starting a run, repeating tasks, pausing a DAG. No tool shows connections or variables, because they hold passwords.

## Installation
Image: `docker build -f deploy/app.Dockerfile --build-arg APP=airflow_mcp .`

| Variable | Meaning |
|---|---|
| `AIRFLOW_VERSION` | `2` or `3` |
| `AIRFLOW_URL` | Where the server reaches Airflow |
| `AIRFLOW_PUBLIC_URL` | Where people open it; a path is allowed |
| `AIRFLOW_LOGIN_PATH` | With one provider its own page, such as `/login/keycloak` in 2 and `/auth/login/keycloak` in 3, else a person has to press a button. `/auth/login` with `KeycloakAuthManager` |
| `KUMOREN_PUBLIC_URL` | The address of the hub for people |
| `AIRFLOW_MCP_SECRET` | 32 characters or more. A new one ends all keys |
| `BIND`, `PORT` | `127.0.0.1` and `4200` without them |

1. The proxy of Airflow sends `/kumoren/` with its path to port 4200. The gateway reaches `/mcp` there from inside. With `KeycloakAuthManager` addresses and headers get up to 8 KB: nginx here and before the hub needs `proxy_buffer_size 32k`, `proxy_buffers 8 32k` and `large_client_header_buffers 4 32k`.
2. `server read http://airflow-mcp:4200/mcp` in the hub prints the tools. Put this in place of `"key": "shared"`, choose modes and publish it:

```json
{"authorization_endpoint": "https://airflow.example/kumoren/authorize",
 "token_endpoint": "https://airflow.example/kumoren/token",
 "client_id": "kumoren", "scope": ""}
```

## Checked
Airflow 2.7.3, 2.11.2, 3.0.6 and 3.4.1 with `FabAuthManager` and 3.4.1 with `KeycloakAuthManager`, behind nginx and Keycloak 26.8, through the hub and agentgateway. One password connects the person. An `Op` starts and repeats runs and reads logs; a `Viewer` cannot start one. CI does not run Airflow.

## Alternatives
- **A plugin in Airflow that takes tokens of Keycloak:** works, but the owner wants no change there.
- **One technical user:** every agent could do what it can, and the log would name it. Airflow 3 with OAuth gives no token for a password at all.
- **A published MCP server** runs in Airflow or needs a password for it.

## Consequences
- The key can do all that the person can in Airflow, also what no tool offers. Only this server can open it.
- Who signs out of Airflow ends the key too, within the hour. The next sign-in to Kumoren connects again.
- A session ends as Airflow says, after 30 days by default. With `KeycloakAuthManager` it ends with the session at Keycloak: 30 minutes without a call by default. "Revoke refresh token" has to stay off there.
- The hub takes no key above 8 KB, so somebody with hundreds of groups in the tokens of Keycloak gets none.
- An Airflow 2 whose `[api] auth_backends` leaves out `session`, the default, does not take the key. One with a public role is not supported: it answers strangers too.
- Somebody without the right to see any DAG cannot be told from a stranger, so they stay on the page of Airflow at their first sign-in.
