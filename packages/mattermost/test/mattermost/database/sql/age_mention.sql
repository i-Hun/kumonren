update mattermost.pushed_mention
set written_ms = (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400001
where request_id = $1;
