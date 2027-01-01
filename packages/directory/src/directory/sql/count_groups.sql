-- How many `find_groups.sql` finds on all pages.
select count(*) as total
from directory.team_group
where ($1 = '' or id = $1)
  and ($2 = '' or lower(name) = lower($2))
  and ($3 = '' or external_id = $3);
