-- One split for one turn. The same turn at the same moment waits here and then
-- inserts nothing; the caller compares it with the stored row.
insert into delegation.split (
  lead_turn_id,
  lead_session_id,
  person,
  team,
  digest,
  lead_agent,
  deadline
)
values (
  $1, $2, $3, $4, $5, $6,
  clock_timestamp() + $7::int * interval '1 second'
)
on conflict (lead_turn_id) do nothing;
