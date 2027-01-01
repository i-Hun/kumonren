-- The chat took this many messages of the result.
update mattermost.post
set sent_parts = greatest(sent_parts, $2), failing_since = null
where post_id = $1 and surface = $3;
