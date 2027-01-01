select m.machine_id from sessions.machine_choice c
join sessions.machine m on m.machine_id = c.machine_id
where m.person_id = $1 and c.session_id = $2;
