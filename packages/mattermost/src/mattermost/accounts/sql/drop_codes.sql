-- The open code of a person, and codes that nobody can use any more.
delete from mattermost.link_code
where person_id = $1 or expires_at <= clock_timestamp();
