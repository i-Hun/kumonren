select decision, request_key from tasks.tried where task_id = $1 order by position;
