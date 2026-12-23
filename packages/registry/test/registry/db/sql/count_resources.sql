-- A test sees whether a refused or broken call left something behind.
select count(*) as found
from registry.resource
where scope = $1;
