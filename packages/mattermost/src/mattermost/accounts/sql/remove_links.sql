-- The old link of this person and of this account on this chat.
delete from mattermost.account
where surface = $1 and (person_id = $2 or mattermost_user_id = $3);
