-- Owner: packages/tasks. Who created the card for the agent asked that a person
-- accepts its result, also where the autonomy level asks for nobody. The choice
-- holds through every later assignment.
alter table tasks.task
  add column person_checks boolean not null default false;
