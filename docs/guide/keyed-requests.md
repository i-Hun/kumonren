# Keyed requests

A command of an agent can call an HTTPS API with a token that the sandbox never holds. The sandbox names a key; the hub checks the request against your grant, reads the token, sends the request itself and returns the status.

## Grant a key

Write `grants.json`, a list of grants:

```json
[
  {
    "key": "tracker",
    "host": "tracker.example.com",
    "methods": ["GET", "POST"],
    "paths": ["/api/issues"],
    "people": [],
    "teams": ["team/sales"],
    "token_file": "/grants/tracker",
    "response_fields": ["id", "state.name"]
  }
]
```

- `host` is one exact name on port 443. It must resolve to a public address, and the host lists of the sandboxes must allow it.
- `methods` and `paths` are exact. A path holds no query.
- `people` (ids) and `teams` say whose conversations may use the key. Program keys cannot.
- `token_file` holds a bearer token.
- `response_fields` are the only fields of a JSON answer that the command sees. Without them it sees the status alone. A write whose body a person approved returns the status alone.

In Compose, put `grants.json` and the token files into one directory, set `KUMONREN_SANDBOX_GRANTS_DIR` to it and `KUMONREN_SANDBOX_GRANTS_FILE` to `/grants/grants.json`. In Kubernetes, put the same files into a Secret and name it in `hub.sandboxGrantsSecret`. Only the hub sees them.

## Use it

The command of the `bash` tool starts with `kumonren-get`, followed by a script that prints the request:

```sh
kumonren-get printf '{"key":"tracker","host":"tracker.example.com","method":"GET","path":"/api/issues"}'
```

A `body`, for POST, PUT or PATCH, is JSON as a string. A write may wait for your answer, as other actions that cannot be undone do; see [tool approvals](approvals.md). Tell the agent in its instructions which keys exist.

## Renew and withdraw

The hub reads the token file at each request. Whatever rewrites the file, such as Vault Agent, renews a short-lived token without a restart. Rewrite it well before the old token ends: Kubernetes needs a minute or more to bring a changed Secret into the hub. To stop a key for everybody, empty its file. A change of `grants.json` needs a restart of the hub.

To take a key from one agent at once, without a restart, use the `hub` command of [Run it](operator.md):

```sh
hub keyed withhold tracker team/sales/reports
```

| Agent | Its address |
|---|---|
| a [written agent](quarantine.md) | `company/NAME`, `team/TEAM/NAME` or `personal/PERSON-ID/NAME` |
| the agent of a person, where no written agent was chosen | `personal/PERSON-ID` |
| the agent of a team, where no written agent was chosen | `team/TEAM` |

`hub people` prints the ids. The next request is refused, also one that waits for approval, and also from agents that this agent hands work to. A request already sent is not recalled. `keyed list` shows what is withheld and `keyed allow tracker team/sales/reports` gives the key back. Each change is in the action log; a key that the log cannot hold is written as `key_sha256`, as `sha256sum` prints it.

Other agents keep the key. A written agent cannot make schedules or wake-ups, and has no tool to make a card. When it splits its work, each part has a card, and a later run of that card is again the agent of the part, or is refused when that agent is gone. A schedule, wake-up or card that the agent of a person made runs as that agent, so it loses its keys too. A schedule or wake-up in a conversation where a written agent was chosen since runs as the written one.

A restore keeps what `rights.tsv` withholds ([backup](../BACKUP.md)). After a rollback to a release without this command the key works again. A release that knows only written agents does not refuse the agent of a person or a team.
