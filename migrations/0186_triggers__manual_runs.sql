-- Owner: packages/triggers. Applied migrations are never edited; add a new file.

-- Manual slots are separate from times and events. Retain the request key
-- after history expires so a late retry cannot start another turn.
create table triggers.manual_run (
  trigger_id text not null,
  request_digest bytea not null,
  slot bigint generated always as identity (increment by -1) unique,
  primary key (trigger_id, request_digest),
  check (slot < 0)
);

alter table triggers.manual_run
  add foreign key (trigger_id) references triggers.trigger (id) on delete cascade;
