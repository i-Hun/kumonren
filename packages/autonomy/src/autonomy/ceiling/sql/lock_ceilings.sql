-- A change waits for the decisions in flight that read the limits of the board.
select true as locked
from pg_advisory_xact_lock(hashtextextended('autonomy.ceiling:' || $1::text, 0));
