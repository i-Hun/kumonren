-- One new call at a time in a turn, until the end of the transaction.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('mcp_calls.turn:' || $1::text, 0));
