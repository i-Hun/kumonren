-- DELETE and lock_machine contend on the very same row.
delete from sessions.machine where person_id = $1 and machine_id = $2;
