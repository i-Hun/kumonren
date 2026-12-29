-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- The disk that a card of a personal agent keeps until it is closed.
-- A row stays until the disk is removed, so a removal that fails is tried again.
create table tasks.card_disk (
  name text primary key check (name <> ''),
  board_id text not null,
  task_id text not null,
  unique (board_id, task_id),
  foreign key (task_id, board_id) references tasks.task (task_id, board_id)
);
