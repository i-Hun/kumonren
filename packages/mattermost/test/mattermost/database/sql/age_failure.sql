-- The chat has taken nothing of this post for an hour more.
update mattermost.post set failing_since = failing_since - interval '1 hour'
where post_id = $1;
