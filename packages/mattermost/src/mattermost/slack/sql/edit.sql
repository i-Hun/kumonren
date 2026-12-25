-- A message that was changed while it waited.
update mattermost.slack_post set message = $2 where post_id = $1;
