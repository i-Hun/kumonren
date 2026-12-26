-- No post written before now, plus the overlap $1 of the reader, is read, by the
-- clock of the database. The floor never goes back.
insert into mattermost.restored (floor_ms)
values ((extract(epoch from clock_timestamp()) * 1000)::bigint + $1)
on conflict (only_row)
do update set floor_ms = greatest(mattermost.restored.floor_ms, excluded.floor_ms);
