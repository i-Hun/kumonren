-- Serialize ordinary creation and distribution changes for this person.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('triggers.person/' || $1::text, 0));
