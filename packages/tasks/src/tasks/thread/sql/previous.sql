select d.sequence from tasks.thread_delivery d
where d.task_id = $1 and d.claim_no = $2 and d.comment_id = $3
order by d.version desc limit 1;
