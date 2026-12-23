-- Every fact of a turn whose row lock the caller holds. It is a statement of
-- its own: a statement that waits for the lock may read the clock and the
-- answer before the wait.
select
  t.turn_id,
  t.session_id,
  t.state,
  t.claim_key,
  t.claim_number,
  coalesce(t.lease_expires_at > clock_timestamp(), false) as lease_live,
  t.stop_requested_at is not null as stop_requested,
  -- Never tell a late worker to interrupt a sandbox now used by another
  -- turn. The final silence window is for finishing an interruption only.
  (t.sandbox_name = '' or (t.state = 'running'
    and t.lease_expires_at > clock_timestamp() + make_interval(secs => $2::int)))
    is true as may_interrupt,
  t.failure_code,
  m.body as question,
  a.body as answer,
  a.private_draft
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id
where t.turn_id = $1;
