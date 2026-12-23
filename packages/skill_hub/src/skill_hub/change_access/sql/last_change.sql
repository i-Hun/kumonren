-- What the last change says about this scope.
select change, given, changed_by
from skill_hub.access
where scope = $1 and name = $2 and with_scope = $3
order by change desc
limit 1;
