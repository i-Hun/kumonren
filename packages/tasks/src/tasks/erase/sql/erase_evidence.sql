-- What checks and the judge kept of these conversations and turns.
with results as (
  delete from tasks.command_result where turn_id = any($2::text[])
)
update tasks.cycle
set gaps = null, output = null
where session_id = any($1::text[]);
