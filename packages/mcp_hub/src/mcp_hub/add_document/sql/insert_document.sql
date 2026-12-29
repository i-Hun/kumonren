-- Stores an immutable document. A name that is taken stays as it was.
insert into mcp_hub.document (name, sha256, body)
values ($1, $2, $3)
on conflict (name) do nothing
returning sha256;
