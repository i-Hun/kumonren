-- Owner: packages/tasks. Unranked cards keep their creation order.
alter table tasks.task add column board_position bigint;
create index task_by_board on tasks.task (board_id);

-- A receipt survives subsequent moves, but not erasure of the board.
create table tasks.reorder_request (
  board_id text not null,
  request_key text not null,
  task_id text not null,
  column_name text not null check (column_name in (
    'todo', 'running', 'blocked', 'review', 'done', 'cancelled'
  )),
  anchor text not null check (anchor <> task_id),
  side text not null check (side in ('before', 'after')),
  primary key (board_id, request_key),
  foreign key (task_id, board_id) references tasks.task (task_id, board_id) on delete cascade,
  foreign key (anchor, board_id) references tasks.task (task_id, board_id) on delete cascade
);
