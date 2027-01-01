-- Nothing has been sent for this post for an hour.
update mattermost.post
set failing_since = failing_since - interval '1 hour',
  failed_at = failed_at - interval '1 hour'
where post_id = $1;
