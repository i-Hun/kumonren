-- The conversations that the board opened for this person's runs of these
-- cards. A chat that took a card on is not one: it has words of its own.
select distinct r.session_id
from tasks.thread_run r
join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
where r.task_id = any($1::text[]) and r.starter = $2
  and c.worker_id like 'agent/%';
