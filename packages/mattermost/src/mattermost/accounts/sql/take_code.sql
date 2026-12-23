-- A code works once, until it expires.
delete from mattermost.link_code
where digest = $1 and expires_at > clock_timestamp()
returning person_id;
