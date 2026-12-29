select a.previous_id from delegation.attempt a
join delegation.part p on p.task_id = a.task_id
where p.session_id = $1 order by ordinal;
