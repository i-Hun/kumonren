-- A message of the person has set a mode in this conversation.
insert into autonomy.change (person, session_id, used_sequence)
values ($1, $2, $3)
on conflict (person, session_id) do update
set used_sequence = greatest(autonomy.change.used_sequence, excluded.used_sequence);
