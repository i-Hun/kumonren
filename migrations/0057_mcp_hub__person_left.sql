-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.

-- The servers that a person disconnected. No sign-in connects them again, only the
-- person does, and that takes the row away.
create table mcp_hub.person_left (
  server text not null references mcp_hub.server (name),
  person text not null check (person <> ''),
  left_at timestamptz not null default clock_timestamp(),
  primary key (server, person)
);

create index person_left_person on mcp_hub.person_left (person);
