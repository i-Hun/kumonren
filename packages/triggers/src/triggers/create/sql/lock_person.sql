-- One creation of a person at a time, so the limit holds.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('triggers.person/' || $1::text, 0));
