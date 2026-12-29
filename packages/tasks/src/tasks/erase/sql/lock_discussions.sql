-- No new delivery of a comment that is being erased.
select t.task_id from tasks.task t where exists (
  select 1 from tasks.comment c where c.task_id = t.task_id
    and c.kind in ('person', 'answer') and c.author = $1
) order by t.task_id for update;
