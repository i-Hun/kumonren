select n.id, t.board_id, n.task_id, n.claim_no, n.event, o.session_id, o.turn_id,
  left(t.title, 512) as title,
  left(coalesce(q.body, c.block_note, c.result, ''), 3500) as detail
from tasks.notice n join tasks.origin o on o.task_id = n.task_id
join tasks.task t on t.task_id = n.task_id
left join tasks.claim c on c.task_id = n.task_id and c.claim_no = n.claim_no
left join tasks.comment q on q.task_id = n.task_id and q.comment_id = n.comment_id
order by n.id;
