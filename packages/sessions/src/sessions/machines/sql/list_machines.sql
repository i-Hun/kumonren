select machine_id, name from sessions.machine where person_id = $1 order by name, machine_id;
