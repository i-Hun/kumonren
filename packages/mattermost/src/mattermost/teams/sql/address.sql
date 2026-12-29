-- The conversation of a channel and the server that takes its messages.
select conversation_id, service_url
from mattermost.teams_conversation
where channel_id = $1;
