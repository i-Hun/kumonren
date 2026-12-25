-- Owner: packages/memory. Applied migrations are never edited; add a new file.

-- The turn in which the agent of a person wrote a record for them. Null: a
-- person wrote it, or it is the copy that they shared.
alter table memory.record
  add column turn_id text check (turn_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  add check (turn_id is null or (person is not null and source_id is null));

-- The ids of deleted records that an agent wrote, without their text: the same
-- call may come again, and it must not bring back what the person deleted.
create table memory.deleted_record (
  record_id text primary key check (record_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  deleted_at timestamptz not null default clock_timestamp()
);
