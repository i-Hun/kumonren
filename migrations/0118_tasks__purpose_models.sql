-- Owner: packages/tasks. Same personal and team scopes as board_model.
create table tasks.purpose_model (
  board_id text not null,
  purpose text not null check (purpose in
    ('chat', 'subagent', 'specialist', 'review', 'judge', 'scheduled', 'compaction')),
  model text not null check (model <> ''),
  primary key (board_id, purpose)
);

-- A replay of an operation keeps the choice, not a copy of credentials or prices.
create table tasks.model_pin (
  board_id text not null,
  purpose text not null,
  operation text not null,
  model text not null check (model <> ''),
  source text not null,
  primary key (board_id, purpose, operation)
);
