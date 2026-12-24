-- Connections to this database, other than the asking one, that hold a
-- transaction open while they wait. A single statement in flight does not count,
-- nor does another database of the server. This function is the source of the
-- view pg_stat_activity.
select count(*) as open
from pg_stat_get_activity(pg_backend_pid()) as own
join pg_stat_get_activity(null) as activity
  on activity.datid = own.datid and activity.pid <> own.pid
where activity.state like 'idle in transaction%';
