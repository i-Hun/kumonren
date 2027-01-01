-- Whether the agent has worked on a card in this conversation.
select exists (
  select 1 from tasks.thread_run where session_id = $1
) as ran;
