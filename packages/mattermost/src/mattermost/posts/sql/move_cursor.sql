-- A cursor never goes back.
insert into mattermost.channel (channel_id, cursor_ms) values ($1, $2)
on conflict (channel_id)
do update set cursor_ms = greatest(mattermost.channel.cursor_ms, excluded.cursor_ms);
