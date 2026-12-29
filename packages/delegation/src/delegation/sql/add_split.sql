-- A concurrent retry waits here, then compares the stored call.
insert into delegation.split (
  lead_turn_id,
  call_id,
  lead_session_id,
  person,
  team,
  digest,
  lead_agent,
  lead_model,
  background,
  deadline
)
values (
  $1, $2, $3, $4, $5, $6, $7, $8, $9,
  clock_timestamp() + $10::int * interval '1 second'
)
on conflict (lead_turn_id, call_id) do nothing;
