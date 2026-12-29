select c.comment_id, c.author, c.kind, c.body, c.version, c.question_id,
  c.turn_id,
  to_char(c.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') as created_at
from tasks.comment c
join tasks.task t on t.task_id = c.task_id
where t.board_id = $1 and t.task_id = $2
order by c.position;
