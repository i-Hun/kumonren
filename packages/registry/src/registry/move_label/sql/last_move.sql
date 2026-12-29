-- Where the label points now.
select move, version, moved_by
from registry.resource_label
where scope = $1 and kind = $2 and name = $3 and label = $4
order by move desc
limit 1;
