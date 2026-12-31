-- Owner: packages/autonomy. Applied migrations are never edited; add a new file.

-- A limit on what the agent does without a person on one board, or on one card
-- of it, below the level of the installation. Without a row there is no limit.
-- The task is empty for the whole board.
create table autonomy.ceiling (
  board text not null check (board <> ''),
  task text not null default '',
  level text not null check (level in ('reversible', 'read')),
  primary key (board, task)
);
