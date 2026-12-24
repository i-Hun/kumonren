-- How far a channel was read.
select cursor_ms from mattermost.channel where channel_id = $1;
