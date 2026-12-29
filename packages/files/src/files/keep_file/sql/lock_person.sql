-- One new file of a person at a time, or two could pass the limit together.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('files.person:' || $1::text, 0));
