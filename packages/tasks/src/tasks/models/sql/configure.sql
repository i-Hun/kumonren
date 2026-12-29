-- A scheduled member did not agree to pay for the replacement model.
-- An already started attempt, including a pending opening, stays frozen.
with unschedule as (
  update tasks.plan p
  set start_at = null, start_by = null, start_claim = null,
    start_note = 'the board model changed, schedule the start again'
  from tasks.task t
  where t.task_id = p.task_id and p.start_at is not null and t.board_id = $1
    -- A personal card keeps its time: without one it would start at once.
    and t.board_id like 'team/%'
    and t.card_model is null and t.status in ('todo', 'ready')
)
insert into tasks.board_model (board_id, model) values ($1, nullif($2, ''))
on conflict (board_id) do update set model = excluded.model;
