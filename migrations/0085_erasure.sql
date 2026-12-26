-- Owner: packages/erasure. Applied migrations are never edited; add a new file.
-- What was erased (ADR-0103), so that a restore of an older copy erases it
-- again. No text of anybody is here.

create schema erasure;

create table erasure.tombstone (
  kind text not null check (kind in ('person', 'conversation')),
  -- The id of the person or of the session.
  subject text not null check (subject <> ''),
  -- Microseconds since 1970.
  erased_at bigint not null check (erased_at > 0),
  -- Disks that are still to be removed.
  disks text[] not null default '{}',
  primary key (kind, subject)
);
