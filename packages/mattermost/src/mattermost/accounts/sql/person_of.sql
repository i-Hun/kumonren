-- The person behind a Mattermost account.
select person_id from mattermost.account where mattermost_user_id = $1;
