-- A message of the result is about to go into a thread.
update mattermost.post set sending_part = $2 where post_id = $1 and surface = $3;
