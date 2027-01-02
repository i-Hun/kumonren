-- Owner: packages/tasks. Applied migrations are never edited; add a new file.
-- The turn in which the agent said that it cannot finish the card, and why.
-- It counts when that turn ends; another turn of the card does not see it.
alter table tasks.task
  add column declared_turn text,
  add column declared_reason text check (declared_reason <> ''),
  add constraint task_declared_turn_with_reason
    check ((declared_turn is null) = (declared_reason is null));
