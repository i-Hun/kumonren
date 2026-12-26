-- Every record of this person, the copies that they gave to teams included.
select record_id
from memory.record
where author = $1;
