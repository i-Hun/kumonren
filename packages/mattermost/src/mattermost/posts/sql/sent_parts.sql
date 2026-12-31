-- How many messages of the result went to the chat.
select sent_parts from mattermost.post where post_id = $1 and surface = $2;
