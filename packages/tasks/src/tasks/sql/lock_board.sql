-- One change at a time of the links of a board, and of what waits on them.
-- Always taken before any row lock.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('tasks.board:' || $1::text, 0));
