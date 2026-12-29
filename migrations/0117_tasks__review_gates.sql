-- Owner: packages/tasks. Never infer a new class from old card text.
alter table tasks.task
  add column review_class text not null default 'legacy',
  add constraint review_class_policy check (review_class = 'legacy' or
    (agent_review and review_class in ('result', 'change')));

-- A verdict is the terminal answer of the bound opening, not a flag that
-- can travel to another submission. Keep both openings through retries.
alter table tasks.claim
  add column verification_session text,
  add column verification_turn text unique,
  add constraint verification_opening check (
    (verification_session is null) = (verification_turn is null)
    and verification_session <> review_session and verification_turn <> review_turn
  );
