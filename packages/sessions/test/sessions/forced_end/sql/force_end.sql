-- Ends a turn without the decisions, so only the table can refuse it.
update sessions.turn
set
  state = $2,
  failure_code = case when $2 = 'failed' then 'forced' end,
  finished_at = clock_timestamp()
where turn_id = $1;
