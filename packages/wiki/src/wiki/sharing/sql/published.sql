-- Only currently authorized (team || '') as team/owner pairs. The assembler receives no owner ids.
select (project_id || '') as project_id, (team || '') as team, (project || '') as project, left(alias_id, 8) as contributor, (field || '') as field, (value || '') as value,
  max(decided_at) over (partition by project_id) at time zone 'utc' as confirmed_at
from wiki.live_contribution
where (team || '/' || owner_scope) = any($1::text[]) and ($2::text = '' or project_id = $2)
order by project_id, field, value, contributor;
