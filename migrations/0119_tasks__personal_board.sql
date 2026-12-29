-- Owner: packages/tasks. Personal drafts have no worker until assigned.
alter table tasks.reorder_request drop constraint reorder_request_column_name_check;
alter table tasks.reorder_request add constraint reorder_request_column_name_check
  check (column_name in ('draft', 'todo', 'running', 'blocked', 'review', 'done', 'cancelled'));

create index personal_dispatch on tasks.task (created_at, task_id)
  where board_id like 'person/%' and assignee = 'agent' and status in ('ready', 'running');

-- Keep the distinction between a missing opening and one erased after dispatch.
alter table tasks.claim add column opened boolean not null default false,
  add column run_failure text;

-- A tool-created card can address only the conversation that created it.
create table tasks.origin (
  task_id text primary key references tasks.task (task_id) on delete cascade,
  session_id text not null,
  turn_id text not null
);
create index origin_session on tasks.origin (session_id);

-- Commit an address with each event, not another copy of private text.
create table tasks.notice (
  id bigint generated always as identity primary key,
  task_id text not null references tasks.origin (task_id) on delete cascade,
  claim_no int not null,
  event text not null check (event in ('question', 'blocked', 'review', 'done', 'cancelled')),
  comment_id text not null default '',
  unique (task_id, claim_no, event, comment_id)
);
