-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.

-- The key of one person for one server, encrypted like the shared keys. It goes
-- only with the calls of this person.
create table mcp_hub.person_key (
  server text not null references mcp_hub.server (name),
  person text not null check (person <> ''),
  -- The address that it is for. A server that moved gets no key.
  url text not null check (url <> ''),
  sealed bytea not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (server, person)
);

-- To forget the keys of a person who was disabled.
create index person_key_person on mcp_hub.person_key (person);
