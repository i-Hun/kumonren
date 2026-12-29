-- Consumed under the destination session lock in the message transaction.
delete from tasks.notice n using tasks.origin o
where n.id = $1 and o.task_id = n.task_id and o.session_id = $2 and o.turn_id = $3;
