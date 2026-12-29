-- The dispatcher owns the fence: Oban also writes through its own pool.
create table jobs.leadership (
  singleton boolean primary key default true check (singleton),
  epoch bigint not null default 0 check (epoch >= 0),
  backend integer not null default 0
);
insert into jobs.leadership default values;

-- Only contenders call this, once per poll on the same direct session. Never
-- re-enter the session lock on a heartbeat. The update waits out old writers.
create function jobs.campaign() returns bigint language plpgsql as $$
begin
  if not pg_try_advisory_lock(170219, 74) then
    return 0;
  end if;
  update jobs.leadership set epoch = epoch + 1, backend = pg_backend_pid();
  return (select epoch from jobs.leadership);
end
$$;

-- FOR SHARE is held until commit. Check the actual lock too: a disconnected
-- leader must lose even before a successor can increment the row.
create function jobs.fence(writer text) returns integer language plpgsql as $$
declare
  leader jobs.leadership;
begin
  leader := (select l from jobs.leadership l for share);
  if leader.epoch = 0 and writer not like 'kumonren:%' then
    -- An independent queue before any hub has ever taken this database.
    return 0;
  end if;
  if leader.epoch is null or leader.epoch = 0
     or writer is distinct from 'kumonren:' || leader.epoch
     or not exists (
       select 1 from pg_lock_status() as held
       where held.locktype = 'advisory' and held.granted
         and held.mode = 'ExclusiveLock' and held.pid = leader.backend
         and held.classid = 170219 and held.objid = 74 and held.objsubid = 2
         and held.database = (select datid from pg_stat_get_activity(pg_backend_pid()))
     ) then
    raise exception 'stale_epoch' using errcode = 'K0001';
  end if;
  return leader.backend;
end
$$;

create function jobs.fence_queue() returns trigger language plpgsql as $$
begin
  perform jobs.fence(current_setting('application_name'));
  return null;
end
$$;

create trigger fence_queue before insert or update or delete or truncate on jobs.oban_jobs
  for each statement execute function jobs.fence_queue();
create trigger fence_peer before insert or update or delete or truncate on jobs.oban_peers
  for each statement execute function jobs.fence_queue();
