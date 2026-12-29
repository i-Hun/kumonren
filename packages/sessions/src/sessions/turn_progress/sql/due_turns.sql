-- Hints only. The owner and deadlines are checked again under both locks.
select turn_id, claim_number from sessions.turn t
where state = 'running' and stop_requested_at is null and waiting_until is null
  and lease_expires_at > clock_timestamp()
  -- A model may have answered during grace or before its maximum duration.
  and (warned_at is not null or (
    progress_at + make_interval(secs => $1::int) <= statement_timestamp()
    and (progress_step = 'model' or protected_until is null or protected_until <= statement_timestamp())
    and (local_until is null or local_until <= statement_timestamp())
    and not exists (
      select 1 from sessions.turn_dispatch d
      where d.turn_id = t.turn_id and d.claim_number = t.claim_number
        and d.deadline > statement_timestamp()
    )
  ))
order by progress_at, turn_id;
