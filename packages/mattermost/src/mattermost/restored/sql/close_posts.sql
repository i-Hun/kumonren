-- Nothing is delivered for a post from before the restore.
update mattermost.post set done_at = clock_timestamp() where done_at is null;
