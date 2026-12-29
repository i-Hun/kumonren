-- A prior attempt's receipt cannot mark a new delivery as read.
select distinct on (d.comment_id) d.comment_id, d.version, d.session_id, d.sequence
from tasks.thread_delivery d join tasks.comment c
  on c.task_id = d.task_id and c.comment_id = d.comment_id and c.version = d.version
where d.task_id = $1
order by d.comment_id, d.claim_no desc;
