-- Whether no record names the object now.
select count(*) as found
from objects.stray
where name = $1;
