-- The messages of a channel that wait, the oldest first.
select post_id, user_id, message, files, received_ms
from mattermost.slack_post
where channel_id = $1
order by received_ms;
