-- The set-based form of `domain.follow_parents` for the children of a task that
-- became done: a `todo` child with no unfinished parent becomes `ready`. A child
-- that changes meanwhile is checked again and left alone unless it is `todo`.
update tasks.task as child
set status = 'ready'
from tasks.link as freed
where freed.parent_id = $1
  and child.task_id = freed.child_id
  and child.status = 'todo'
  and not exists (
    select 1
    from tasks.link as link
    join tasks.task as parent on parent.task_id = link.parent_id
    where link.child_id = child.task_id and parent.status <> 'done'
  );
