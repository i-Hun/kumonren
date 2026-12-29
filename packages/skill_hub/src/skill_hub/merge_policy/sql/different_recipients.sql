-- A recipient of any skill must be a recipient of every skill in the group.
select 1 as difference
from skill_hub.shared
where scope = $1 and name = any($2::text[])
group by with_scope
having count(*) <> cardinality($2::text[])
limit 1;
