-- One change of the copy at a time: a change reads before it writes, and what it
-- reads decides the roles of people.
select 1 as held
from pg_advisory_xact_lock(hashtextextended('directory.write', 0));
