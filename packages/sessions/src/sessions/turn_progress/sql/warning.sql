select progress_step, pause_reason from sessions.turn
where turn_id = $1 and state = 'running' and stop_requested_at is null
  and warned_at is not null;
