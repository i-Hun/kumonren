-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.
create schema mcp_hub;

-- The database itself checks that the digest belongs to the body.
create table mcp_hub.document (
  name text primary key,
  sha256 text not null,
  body text not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint document_digest_matches_body
    check (sha256 = encode(sha256(convert_to(body, 'UTF8')), 'hex'))
);

-- Which documents a turn has read. Only these may be cited in its answer.
create table mcp_hub.document_read (
  turn_id text not null,
  document_name text not null references mcp_hub.document (name),
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, document_name)
);

create function mcp_hub.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'mcp_hub.% is append-only', tg_table_name;
end
$$;

create trigger document_is_immutable
before update or delete or truncate on mcp_hub.document
for each statement execute function mcp_hub.refuse_change();

create trigger document_read_is_append_only
before update or delete or truncate on mcp_hub.document_read
for each statement execute function mcp_hub.refuse_change();
