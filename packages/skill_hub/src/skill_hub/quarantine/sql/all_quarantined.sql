-- The agents whose latest decision holds them.
select scope, name from (
  select distinct on (scope, name) scope, name, quarantined
  from skill_hub.agent_quarantine
  order by scope, name, revision desc
) as latest
where quarantined
order by scope, name;
