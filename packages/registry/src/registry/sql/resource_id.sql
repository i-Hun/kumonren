-- The immutable identity of this lifetime of the record.
select resource_id
from registry.resource
where scope = $1 and kind = $2 and name = $3 and scope = any($4);
