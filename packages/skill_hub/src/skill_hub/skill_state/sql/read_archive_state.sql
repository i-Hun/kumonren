-- The latest revision is the authoritative archive state.
select change, archived
from skill_hub.archive
where scope = $1 and name = $2
order by change desc
limit 1;
