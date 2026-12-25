-- A message that was deleted while it waited.
delete from mattermost.slack_post where post_id = $1;
