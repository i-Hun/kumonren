-- A whole board with its attempts, plans and links.
with cycles as (
  delete from tasks.cycle c using tasks.task t
  where c.task_id = t.task_id and t.board_id = $1
),
plans as (
  delete from tasks.plan p using tasks.task t
  where p.task_id = t.task_id and t.board_id = $1
),
claims as (
  delete from tasks.claim c using tasks.task t
  where c.task_id = t.task_id and t.board_id = $1
),
links as (
  delete from tasks.link where board_id = $1
)
delete from tasks.task where board_id = $1;
