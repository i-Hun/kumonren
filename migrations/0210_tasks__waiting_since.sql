-- Owner: packages/tasks. When a card last came to wait for a person, so that
-- the chat tells of it once. Null for cards that already waited: an upgrade
-- tells of nothing old.
alter table tasks.task add column waiting_since timestamptz;

create function tasks.note_waiting() returns trigger language plpgsql as $$
begin
  new.waiting_since := clock_timestamp();
  return new;
end
$$;

-- Also when the reviewer agent leaves a card in review to a person.
create trigger task_came_to_wait
before update of status, agent_review, review_stop on tasks.task
for each row when (
  new.status in ('review', 'blocked')
  and (old.status, old.agent_review, old.review_stop)
    is distinct from (new.status, new.agent_review, new.review_stop)
)
execute function tasks.note_waiting();

create index task_waiting on tasks.task (waiting_since)
  where status in ('review', 'blocked');
