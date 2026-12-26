-- The cards of these turns and the results of the calls that they allowed.
with sends as (
  delete from approvals.send where turn_id = any($1::text[])
)
delete from approvals.request where turn_id = any($1::text[]);
