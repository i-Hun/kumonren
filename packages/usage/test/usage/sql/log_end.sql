-- The end of the log of PostgreSQL, also what is not yet on the disk.
select pg_current_wal_insert_lsn()::text as position;
