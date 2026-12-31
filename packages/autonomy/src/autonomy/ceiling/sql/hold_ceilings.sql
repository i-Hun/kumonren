-- Keeps the limits of the board as they are until the transaction ends.
select true as locked
from pg_advisory_xact_lock_shared(hashtextextended('autonomy.ceiling:' || $1::text, 0));
