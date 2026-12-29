delete from sessions.machine_choice c using sessions.machine m
where m.machine_id = c.machine_id and m.person_id = $1 and c.session_id = $2;
