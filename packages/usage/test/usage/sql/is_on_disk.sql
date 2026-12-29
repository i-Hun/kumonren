-- Whether the disk has more of the log than up to a position.
select pg_current_wal_flush_lsn() > $1::text::pg_lsn as on_disk;
