-- In one order for every caller.
select child_id
from tasks.link
where parent_id = $1
order by child_id;
