-- The channels with a message that waits.
select channel_id, user_id, coalesce(max(received_ms), 0) as last_post_ms
from mattermost.slack_post
group by channel_id, user_id;
