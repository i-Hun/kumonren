-- Agent posts never loop back. An answer already reaches its held call.
select c.comment_id, c.version, c.author, c.body
from tasks.comment c
where c.task_id = $1 and c.kind = 'person'
  and not exists (
    select 1 from tasks.thread_delivery d
    where d.task_id = c.task_id and d.claim_no = $2
      and d.comment_id = c.comment_id and d.version = c.version
  )
order by c.position;
