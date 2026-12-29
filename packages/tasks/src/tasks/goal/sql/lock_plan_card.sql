-- The caller validated evidence and scheduling against this card. Recheck
-- those values while taking the same lock as an edit or assignment.
select board_id from tasks.task where task_id = $1 for update;
