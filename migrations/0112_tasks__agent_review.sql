-- Owner: packages/tasks. Only a new team card can opt in. Text on a card
-- that predates the feature (or arrived through import) grants nothing.
alter table tasks.task
  add column agent_review boolean not null default false,
  add column review_stop text,
  add constraint agent_review_assignment check (not agent_review or
    (review_required and assignee is not distinct from 'agent' and board_id like 'team/%'));

create index task_pending_review on tasks.task (status, task_id)
  where agent_review and review_stop is null;

-- One automated reviewer opening per submission, never a later message.
alter table tasks.claim
  add column review_session text,
  add column review_turn text unique,
  add constraint review_opening check ((review_session is null) = (review_turn is null));
