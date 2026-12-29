-- Whether $2 is $1 or a task that $1 waits for, directly or not.
with recursive ancestor (task_id) as (
  select $1::text
  union
  select link.parent_id
  from tasks.link as link
  join ancestor on link.child_id = ancestor.task_id
)
select exists (select 1 from ancestor where task_id = $2) as cycle;
