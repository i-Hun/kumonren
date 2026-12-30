-- A message that was deleted while it waited.
delete from mattermost.delivered_post where post_id = $1 and surface = $2;
