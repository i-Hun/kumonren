-- A hub that serves requests without leading may add a job. Only the leader
-- takes, changes or removes one, and a former leader still adds nothing.
create or replace function jobs.fence_queue() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' and tg_table_name = 'oban_jobs'
     and current_setting('application_name') not like 'kumonren:%' then
    return null;
  end if;
  perform jobs.fence(current_setting('application_name'));
  return null;
end
$$;
