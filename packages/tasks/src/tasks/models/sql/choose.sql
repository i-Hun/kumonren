with unschedule as (
  update tasks.plan
  set start_at = null, start_by = null, start_claim = null,
    start_note = 'the card model changed, schedule the start again'
  where task_id = $1 and start_at is not null
    -- A personal card keeps its time: without one it would start at once.
    and not exists (
      select 1 from tasks.task t
      where t.task_id = $1 and t.board_id like 'person/%'
    )
)
update tasks.task set card_model = nullif($2, '') where task_id = $1;
