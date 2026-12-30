-- Hold the rows against foreign-key references while their dependents are erased.
with locked as (
  select name from mcp_hub.server where scope = $1 for update
)
select count(*) as locked_count from locked;
