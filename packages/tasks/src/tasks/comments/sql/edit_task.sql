-- Preserve the first text's identity, even across later edits. The member
-- who scheduled a start agreed to the previous card, not its replacement.
with unschedule as (
  update tasks.plan
  set start_at = null, start_by = null, start_claim = null,
    start_note = 'the task changed, schedule the start again'
  where task_id = $1 and start_at is not null
    -- A personal card keeps its time: without one it would start at once.
    and not exists (
      select 1 from tasks.task t
      where t.task_id = $1 and t.board_id like 'person/%'
    )
)
update tasks.task
set title = $2, body = $3, created_text_digest = coalesce(created_text_digest, $4)
where task_id = $1;
