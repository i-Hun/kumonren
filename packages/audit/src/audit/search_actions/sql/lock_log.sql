-- Waits for every transaction that has written an entry and not ended. New ones
-- wait behind this one, so it gives up soon.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('audit.action', 0));
