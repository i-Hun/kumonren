-- The conversations that worked on a task of this board, or the tasks of
-- this board that a conversation worked on. An empty value matches nothing.
select r.task_id, r.session_id
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id
where t.board_id = $1 and (r.task_id = $2 or r.session_id = $3)
order by r.claim_no;
