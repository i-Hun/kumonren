-- Now plus the overlap of the poller, by the clock of the database.
insert into mattermost.restored (floor_ms)
values ((extract(epoch from clock_timestamp()) * 1000)::bigint + $1)
on conflict (only_row) do update set floor_ms = excluded.floor_ms, served = false
where mattermost.restored.served;
