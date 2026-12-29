-- Read a fresh snapshot after the session and turn locks, including the clock.
select progress_step, warned_at is not null as warned, stall_recoveries, local_unknown,
       progress_at::text as since,
       (progress_at + make_interval(secs => $1::int) <= statement_timestamp()
        and (protected_until is null or protected_until <= statement_timestamp())
        and (local_until is null or local_until <= statement_timestamp())
        and not exists (
          select 1 from sessions.turn_dispatch d
          where d.turn_id = t.turn_id and d.claim_number = t.claim_number
            and d.deadline > statement_timestamp()
        )
        and (warned_at is null or warned_at + make_interval(secs => $2::int) <= statement_timestamp())) as eligible
from sessions.turn t
where turn_id = $3 and claim_number = $4 and state = 'running' and stop_requested_at is null and waiting_until is null
  and lease_expires_at > clock_timestamp();
