-- A whole board with its attempts, plans and links.
with purposes as (
  delete from tasks.purpose_model where board_id = $1
),
backups as (
  delete from tasks.purpose_backup where board_id = $1
),
pins as (
  delete from tasks.model_pin where board_id = $1
),
settings as (
  delete from tasks.board_model where board_id = $1
),
plan_settings as (
  delete from tasks.board_plan where board_id = $1
),
receipts as (
  delete from tasks.board_request where board_id = $1
),
cycles as (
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
