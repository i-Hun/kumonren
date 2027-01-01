-- How many `find_users.sql` finds on all pages.
select count(*) as total
from directory.entry
where not removed
  and ($1 = '' or id = $1)
  and ($2 = '' or lower(user_name) = lower($2))
  and ($3 = '' or external_id = $3);
