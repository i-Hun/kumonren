-- Owner: packages/memory. Applied migrations are never edited; add a new file.

create schema memory;

-- A record of one person, or the copy of one that its owner shared with a team.
create table memory.record (
  record_id text primary key check (record_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  person text check (person ~ '^[A-Za-z0-9_-]{1,100}$'),
  team text check (team ~ '^team/[a-z0-9-]{1,63}$'),
  text text not null check (char_length(text) between 1 and 4000),
  author text not null check (author ~ '^[A-Za-z0-9_-]{1,100}$'),
  -- The personal record that was copied. It may be gone by now.
  source_id text,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check (num_nonnulls(person, team) = 1),
  check ((team is null) = (source_id is null)),
  check (person is null or person = author),
  -- One copy of a record in a team.
  unique (team, source_id)
);

create index record_of_person on memory.record (person, created_at)
where person is not null;
