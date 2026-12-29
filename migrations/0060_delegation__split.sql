-- Owner: packages/delegation. Applied migrations are never edited; add a new file.
create schema delegation;

-- The work that one turn split among executors. `digest` is what it asked for,
-- `lead_agent` its written agent as scope/name:number, '' for none.
create table delegation.split (
  lead_turn_id text primary key,
  lead_session_id text not null,
  person text not null,
  team text not null,
  digest text not null,
  lead_agent text not null,
  deadline timestamptz not null,
  -- Set once: the lead got the results, or it ended without them.
  closed_at timestamptz
);

create index split_open on delegation.split (deadline) where closed_at is null;

-- One part of a split: its task on the board of the team and the conversation
-- of its executor.
create table delegation.part (
  lead_turn_id text not null references delegation.split (lead_turn_id),
  position int not null check (position >= 0),
  task_id text not null unique,
  session_id text not null unique,
  title text not null,
  primary key (lead_turn_id, position)
);
