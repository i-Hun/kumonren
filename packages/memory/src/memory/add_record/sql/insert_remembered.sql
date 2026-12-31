-- A record that the agent of this person wrote in this turn.
insert into memory.record (record_id, person, author, text, turn_id, agent)
values ($1, $2, $2, $3, $4, nullif($5::text, ''))
on conflict (record_id) do nothing;
