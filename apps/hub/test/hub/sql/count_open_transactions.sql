-- Connections, other than the asking one, that hold a transaction open while
-- they wait. A single statement in flight does not count. This function is the
-- source of the view pg_stat_activity.
select count(*) as open
from pg_stat_get_activity(null) as activity
where activity.pid <> pg_backend_pid()
  and activity.state like 'idle in transaction%';
