-- The sandbox of this turn alone is gone.
update sessions.turn
set sandbox_removed_at = clock_timestamp()
where turn_id = $1 and sandbox_name = sessions.turn_sandbox(turn_id)
  and state <> 'running' and sandbox_removed_at is null
returning turn_id;
