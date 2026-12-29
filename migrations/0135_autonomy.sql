-- Owner: packages/autonomy. Applied migrations are never edited; add a new file.

create schema autonomy;

-- The mode of a person. Without a row it is `normal`. A write locks
-- the row, so that a mode and a difference never cross.
create table autonomy.person (
  person text primary key,
  mode text not null check (mode in ('normal', 'full'))
);

-- Only where a person differs from their mode.
create table autonomy.difference (
  person text not null,
  aspect text not null,
  value text not null check (value in ('ask', 'agent')),
  primary key (person, aspect)
);

-- A tool `server/tool` with a rule of its own.
create table autonomy.tool_rule (
  person text not null,
  tool text not null check (char_length(tool) <= 200),
  value text not null check (value in ('ask', 'agent')),
  primary key (person, tool)
);

-- A conversation with a mode of its own, with the words of the person who asked
-- for it. Erasure deletes these with the conversation and with the person.
create table autonomy.conversation (
  session_id text primary key,
  person text not null,
  mode text not null check (mode in ('normal', 'full', 'ask')),
  quote text check (char_length(quote) <= 500)
);

create index conversation_of_person on autonomy.conversation (person);
