insert into mattermost.imported_account (mattermost_user_id, person_id)
values ($1, $2)
on conflict do nothing;
