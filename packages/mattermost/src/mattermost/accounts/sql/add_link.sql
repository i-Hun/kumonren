-- Link an account to a person.
insert into mattermost.account (mattermost_user_id, person_id) values ($1, $2);
