-- Only the latest decision for the record holds.
select scope, name, revision
from (
  select distinct on (scope, name) scope, name, revision, retired
  from skill_hub.agent_retirement
  order by scope, name, revision desc
) latest
where retired;
