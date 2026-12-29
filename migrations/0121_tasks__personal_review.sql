-- Owner: packages/tasks. A personal card can opt into the same agent review
-- as a team card.
alter table tasks.task
  drop constraint agent_review_assignment,
  add constraint agent_review_assignment check (not agent_review or
    (review_required and assignee is not distinct from 'agent'
      and (board_id like 'team/%' or board_id like 'person/%')));
