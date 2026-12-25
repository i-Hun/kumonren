-- The deadline is in RFC 3339. A closed split expired only if it was closed
-- after its deadline, so what was read once stays true.
select
  lead_turn_id,
  lead_session_id,
  person,
  team,
  digest,
  lead_agent,
  to_char(deadline at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as deadline,
  coalesce(closed_at, clock_timestamp()) >= deadline as expired,
  closed_at is not null as closed
from delegation.split
where lead_turn_id = $1;
