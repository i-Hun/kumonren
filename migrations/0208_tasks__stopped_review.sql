-- Owner: packages/tasks. A card that a person took over from a stopped review
-- keeps its class, so that a return brings the same agent checks back.
alter table tasks.task
  drop constraint review_class_policy,
  add constraint review_class_policy check (review_class = 'legacy' or
    ((agent_review or review_stop is not null)
      and review_class in ('result', 'change')));
