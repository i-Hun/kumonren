-- Owner: packages/instructions. Applied migrations are never edited; add a new file.

create schema instructions;

-- How a person wants their agent to work, in their words. Every change is a new
-- version and the newest is in use; an empty text says that there is none. A
-- turn names its version in its journal, so a version is never changed. Erasure
-- deletes those of a person (ADR-0103).
create table instructions.version (
  person text not null,
  number integer not null check (number > 0),
  text text not null check (char_length(text) <= 4000),
  written_at timestamptz not null default clock_timestamp(),
  primary key (person, number)
);
