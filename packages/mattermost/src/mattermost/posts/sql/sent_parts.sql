-- How many messages of the result are not to be sent: they went to the chat,
-- or may have gone into a thread.
select greatest(sent_parts, sending_part) as sent_parts from mattermost.post where post_id = $1 and surface = $2;
