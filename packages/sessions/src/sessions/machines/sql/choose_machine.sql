insert into sessions.machine_choice (session_id, machine_id, choice_id)
select s.session_id, m.machine_id, $4
from sessions.machine m join sessions.session s on s.session_id = $2
where m.person_id = $1 and m.machine_id = $3
for update of m, s
on conflict (session_id) do update set machine_id = excluded.machine_id,
  choice_id = case when sessions.machine_choice.machine_id = excluded.machine_id
    then sessions.machine_choice.choice_id else excluded.choice_id end
where exists (select 1 from sessions.machine old
  where old.machine_id = sessions.machine_choice.machine_id and old.person_id = $1);
