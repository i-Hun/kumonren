-- The chat did not take what waits for this post. For how many seconds it has
-- taken nothing.
update mattermost.post
set failing_since = coalesce(failing_since, clock_timestamp())
where post_id = $1 and surface = $2
returning extract(epoch from clock_timestamp() - failing_since)::bigint as seconds;
