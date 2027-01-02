-- Owner: packages/tasks. Existing waits stay quiet until a card waits again.
alter table tasks.task
  add column waiting_since timestamptz,
  add column waiting_notified_at timestamptz;

-- Use the same predicate at entry and at delivery. Human review and the
-- blocked codes follow queue_waiting; transient blocks need no person here.
create function tasks.person_wait(card tasks.task) returns text
language sql stable as $$
  select case when card.assignee = 'agent' then case
    when card.status = 'blocked'
      and card.block_code is distinct from 'run_stopped'
      and card.block_code is distinct from 'agent_quarantined'
      and card.block_code is distinct from 'restored'
      and card.block_reason is distinct from 'transient' then 'blocked'
    when card.status = 'review' and card.review_required and not card.agent_review
      and not exists (select 1 from tasks.plan_card p
        where p.task_id = card.task_id and p.project_id <> card.task_id) then 'review'
  end end;
$$;

create function tasks.note_waiting() returns trigger language plpgsql as $$
declare
  kind text := tasks.person_wait(new);
begin
  if kind is not null and (kind is distinct from tasks.person_wait(old)
      or new.claim_no <> old.claim_no) then
    -- Keep entries distinct even if the clock has not advanced.
    new.waiting_since := greatest(clock_timestamp(), old.waiting_since + interval '1 microsecond');
    new.waiting_notified_at := null;
  end if;
  return new;
end;
$$;

create trigger task_came_to_wait
before update of status, assignee, claim_no, review_required, agent_review,
  block_code, block_reason on tasks.task
for each row when (new.board_id like 'team/%' and new.status in ('review', 'blocked'))
execute function tasks.note_waiting();

create index task_waiting on tasks.task (waiting_since, task_id)
  where board_id like 'team/%' and assignee = 'agent'
    and status in ('blocked', 'review')
    and waiting_since is not null and waiting_notified_at is null;
