-- The threads of these conversations.
delete from mattermost.thread where session_id = any($1::text[]);
