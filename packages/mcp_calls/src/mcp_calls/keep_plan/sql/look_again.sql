-- Ends one look ($4) of a line that waits. The time for all looks, $5 minutes,
-- runs from the end of the first.
update mcp_calls.step
set looks = looks + 1,
  look_at = clock_timestamp() + interval '1 minute',
  give_up_at = coalesce(give_up_at, clock_timestamp() + make_interval(mins => $5))
where turn_id = $1 and list_id = $2 and number = $3 and looks = $4
  and (give_up_at is null or give_up_at > clock_timestamp());
