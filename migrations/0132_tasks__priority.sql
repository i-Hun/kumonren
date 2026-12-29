-- Owner: packages/tasks. 0 low, 1 normal, 2 high, 3 urgent.
alter table tasks.task
  add column priority smallint not null default 1
    check (priority between 0 and 3),
  -- The priority of the create request, which a retry must repeat.
  add column created_priority smallint not null default 1
    check (created_priority between 0 and 3);
