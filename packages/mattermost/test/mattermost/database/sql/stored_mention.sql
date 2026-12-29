select exists(select 1 from mattermost.pushed_mention where request_id = $1) as stored;
