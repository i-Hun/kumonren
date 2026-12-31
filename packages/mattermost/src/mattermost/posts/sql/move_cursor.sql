-- A cursor never goes back.
insert into mattermost.channel (surface, channel_id, cursor_ms)
values ($1, $2, $3)
on conflict (surface, channel_id)
do update set cursor_ms = greatest(mattermost.channel.cursor_ms, excluded.cursor_ms);
