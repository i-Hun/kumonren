-- A message that was changed while it waited.
update mattermost.delivered_post set message = $2 where post_id = $1 and surface = $3;
