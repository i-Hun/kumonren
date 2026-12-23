-- The tasks of the board that wait for this one. A task that has started does
-- not wait any more. No limit: a caller unlinks every one of them.
select child.task_id
from tasks.link as link
join tasks.task as child on child.task_id = link.child_id
where link.board_id = $1
  and link.parent_id = $2
  and child.status in ('todo', 'ready')
order by child.task_id;
