update mattermost.hold
set since = since - make_interval(secs => $2)
where channel_id = $1;
