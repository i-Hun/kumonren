update tasks.comment
set body = $4, version = version + 1
where task_id = $1 and comment_id = $2 and author = $3 and kind = 'person';
