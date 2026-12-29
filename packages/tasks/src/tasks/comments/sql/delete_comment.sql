delete from tasks.comment
where task_id = $1 and comment_id = $2 and author = $3 and kind = 'person';
