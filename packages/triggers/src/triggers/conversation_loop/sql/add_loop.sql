insert into triggers.conversation_loop (
  trigger_id, session_id, max_ticks, spend_micro, min_seconds, max_seconds,
  interval_seconds, stop_condition
)
values ($1, $2, $3, $4, $5, $6, $5, nullif($7, ''));
