-- The row lock orders every change of one record. Only its owner's scope opens
-- it: for anyone else there is no row, as if the record did not exist.
select name
from registry.resource
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
for update;
