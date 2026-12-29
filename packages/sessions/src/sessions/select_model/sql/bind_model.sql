-- Read the winner after waiting for another transaction, not from the
-- snapshot taken before the wait. Do not rewrite an already bound row.
with locked as (
  select model_name from sessions.session where session_id = $1 for update
), bound as (
  update sessions.session set model_name = $2
  where session_id = $1 and exists (select 1 from locked where model_name is null)
  returning model_name
)
select model_name from bound
union all
select model_name from locked where model_name is not null;
