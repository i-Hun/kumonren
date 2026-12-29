-- Owner: packages/tasks. A project is a card that waits for its parts. A plan
-- of several cards may be held until the person starts it.
create table tasks.plan_card (
  task_id text primary key references tasks.task (task_id) on delete cascade,
  project_id text not null references tasks.task (task_id) on delete cascade
    deferrable initially deferred,
  held boolean not null
);
create index plan_card_project on tasks.plan_card (project_id);
create index plan_card_held on tasks.plan_card (project_id) where held;

-- Absent means ask. Only the owner of a personal board writes it.
create table tasks.board_plan (
  board_id text primary key,
  ask boolean not null
);
