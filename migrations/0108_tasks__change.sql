-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- One operator pin per card, independent of the number of attempts. Only an
-- unpinned card has no version. Erasure removes both texts but keeps a version
-- so a late retry cannot put them back.
alter table tasks.task
  add column change_operation text,
  add column change_version bigint check (change_version >= 0),
  add column change_state text not null default '',
  add constraint change_pin_has_version check (
    change_operation is null or change_version is not null
  );

create index task_board_running_change on tasks.task (board_id)
  where status = 'running' and change_operation is not null;
