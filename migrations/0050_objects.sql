-- Owner: packages/objects. Applied migrations are never edited; add a new file.
create schema objects;

-- The objects of the bucket that no record names. An object is here before its
-- first byte is sent and leaves in the transaction that writes its record. It
-- comes back in the transaction that deletes the record. So nothing in the bucket
-- is unknown to the database.
create table objects.stray (
  name text primary key check (name ~ '^[0-9a-f]{64}-[0-9a-f]{32}$'),
  -- `uploaded`: on its way to a record. `dropped`: its record is gone.
  -- `doomed`: it is being deleted, and no record may take it any more.
  state text not null check (state in ('uploaded', 'dropped', 'doomed')),
  since timestamptz not null default clock_timestamp()
);

create index stray_by_age on objects.stray (since);
