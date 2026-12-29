-- Whether the block, question or idea of a notice was handed to the agent.
select exists (
  select 1 from tasks.notice n
  join tasks.handed h on h.task_id = n.task_id and h.claim_no = n.claim_no
    and h.comment_id = n.comment_id
  where n.id = $1
) as handed;
