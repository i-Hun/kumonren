-- Every move but a claim and a block: no lease and no reason is left.
with notify_origin as (
  insert into tasks.notice (task_id, claim_no, event)
  select t.task_id, t.claim_no, $2 from tasks.task t
  join tasks.origin o on o.task_id = t.task_id
  where t.task_id = $1 and $2 in ('done', 'review', 'cancelled')
    -- A project speaks for its parts: only their questions and failures do.
    and not exists (select 1 from tasks.plan_card p
      where p.task_id = t.task_id and p.project_id <> t.task_id)
)
update tasks.task
set status = $2, lease_until = null, block_reason = null, block_note = null,
  block_code = null,
  board_position = case
    when status in ('todo', 'ready') and $2 in ('todo', 'ready') then board_position
  end,
    completed_at = case
      when $2 = 'done' and status <> 'done' then clock_timestamp()
      else completed_at
    end
where task_id = $1;
