select digest from tasks.change_request
where task_id = $1 and request_key = $2;
