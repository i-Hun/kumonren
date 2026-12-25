-- The template did not go out: a later pass may send it.
update mattermost.whatsapp_chat set told_ms = 0 where channel_id = $1;
