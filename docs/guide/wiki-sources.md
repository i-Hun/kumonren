# Team wiki sources

A source shows read-only copies of tracker items, documents or repository files. These are not authored wiki pages. There is no local history, editing, sharing, search, agent tool or model extraction for them. Open the original to make changes.

## Connect a source

1. An administrator enables the installation wiki and publishes an existing [MCP connection](operator.md#tools-of-mcp-servers) for the team or company. Use a trusted server implementing the contract below, with personal keys, and allow the team. Use HTTPS; plain HTTP exposes the user's token and is suitable only for a private test network.
2. The team lead enables the team wiki and connects their own account under **Your accounts**. Readers connect their own accounts there too. No shared or anonymous credentials qualify.
3. In **Wiki**, choose the team. Under **Team sources**, select your connected server, choose tracker, document or repository, and set an interval from 5 to 1,440 minutes. One source per server and kind belongs to this team. Scope the feed at the server; the lead cannot configure a URL, query, command or credential here.

The hub polls for one due source every five seconds per instance. A new source is due immediately. Each pass takes one batch; the next is due one interval after completion. Changing the interval or configuring as a different lead schedules another pass with the existing cursor. The collecting lead must still be active, have publishing rights and be permitted to start background work. Switching off the installation or team wiki hides pages and stops collection without deleting them. Disconnecting removes the team's copies and cursor. Disconnect and reconnect to change destinations.

Last success includes successful empty batches. `sync_failed` means the hub could not authorize collection, reach the server or accept its response. Check the lead's connection, permissions and adapter. The previous cursor, pages and successful time stay intact. A crashed pass can be reclaimed after two minutes. A retained page still requires live access; a server outage can hide it.

## Adapter contract

Publish exactly these two read operations for this integration, both `allow`, without approval rules. Use stateless MCP `2026-07-28`, JSON-RPC `tools/call`, authenticated with the caller's personal bearer token. There is no session, redirect, discovery of alternative endpoints or model call. Return HTTP 200 JSON with matching JSON-RPC version and request id, no error, and `result` containing `isError: false` and `structuredContent` as follows:

- `wiki_changes` takes `{kind, cursor, limit}`. `kind` is `tracker`, `document` or `repository`; `limit` is 50. The first request sends `cursor: ""`. Every response must return a nonempty durable opaque cursor (up to 2,048 bytes), even if the first batch is empty. Return at most 50 changes, one per item. A nonempty batch must advance the cursor. Retrying a cursor must not skip changes. Use stable identifiers across accounts, immutable versions for the exact content and original link, and tombstones for removals. The server must authorize the collecting account to read the feed.

```json
{
  "cursor": "opaque-next",
  "changes": [
    {"op":"put","item":"OPS-4","version":"3","title":"Release","body":"Shipped","url":"https://tracker.example/OPS-4"},
    {"op":"remove","item":"OPS-2"}
  ]
}
```

- `wiki_access` takes `{kind, reader, item, version}`. The hub supplies the signed-in person's ID as `reader`. Authenticate the bearer account and check its **current** permission for that exact item and version. Never grant from the supplied identifier alone. Return e.g. `{"reader":"p42","item":"OPS-4","version":"3","allowed":true}`. Deny unknown versions, deletions and revocations. A missing connection, denial, error or mismatch yields no title, text or link. Grants are not cached.

The web API returns up to ten readable pages. It checks access in parallel batches of up to eleven, skipping denied items, with a five-second budget per scan. **Next pages** appears only if another readable page is confirmed and still current. Slow checks can leave results incomplete; refresh to check again.

Use UTF-8 strings. Item and version are each 1–256 bytes; title up to 512 bytes, nonblank; plain text body up to 50,000 bytes; original HTTPS URL up to 2,048 bytes without credentials. Never include secrets, tokens or signed download URLs. Changes responses are limited to 4,000,000 bytes and five seconds; access responses to 16,384 bytes and one second.

## Page checks

In the team view, checks use current authored team pages, without a model. A page is stale 90 days after last confirmation. A page with no statements or a statement with only a person attribution lacks a citation. `wiki:ID` and `/wiki/ID` must point to a live authored page in the same team. HTTP(S) links are checked for malformed syntax only: the hub never visits links to probe availability.
