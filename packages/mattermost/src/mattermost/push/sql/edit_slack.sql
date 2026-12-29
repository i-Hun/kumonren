-- An edit can change a request that is still waiting but starts no new one.
update mattermost.pushed_mention
set body = $2
where request_id = $1 and not telegram;
