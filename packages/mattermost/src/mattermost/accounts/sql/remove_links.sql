-- The old link of this person and of this account.
delete from mattermost.account
where person_id = $1 or mattermost_user_id = $2;
