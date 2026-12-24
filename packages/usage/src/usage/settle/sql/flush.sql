-- Waits until the disk has everything that was committed before. The empty
-- message is the last record of the log, and with the last argument PostgreSQL
-- writes the log up to it. It locks no row.
select pg_logical_emit_message(false, 'usage', '', true)::text as position;
