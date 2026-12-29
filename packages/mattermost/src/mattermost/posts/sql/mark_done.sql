-- Nothing is left to deliver.
update mattermost.post set done_at = clock_timestamp()
where post_id = $1 and done_at is null;
