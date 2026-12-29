-- What checks and the judge kept of these conversations and turns.
with origins as (
  delete from tasks.origin where session_id = any($1::text[]) or turn_id = any($2::text[])
),
addresses as (
  delete from tasks.thread_delivery where session_id = any($1::text[])
),
bindings as (
  delete from tasks.thread_run where session_id = any($1::text[])
),
posts as (
  delete from tasks.comment where turn_id = any($2::text[])
),
results as (
  delete from tasks.command_result where turn_id = any($2::text[])
)
update tasks.cycle
set gaps = null, output = null
where session_id = any($1::text[]);
