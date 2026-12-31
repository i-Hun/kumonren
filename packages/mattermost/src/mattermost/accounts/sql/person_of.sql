-- The person behind an account of a chat.
select person_id from mattermost.account
where surface = $1 and mattermost_user_id = $2;
