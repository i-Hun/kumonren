-- Whom the account $1 and the person $2 are linked to now, and whether this link
-- came from an import before.
select
  coalesce((
    select person_id from mattermost.account where mattermost_user_id = $1
  ), '') as person_of_account,
  coalesce((
    select mattermost_user_id from mattermost.account where person_id = $2
  ), '') as account_of_person,
  exists (
    select 1 from mattermost.imported_account
    where mattermost_user_id = $1 and person_id = $2
  ) as imported_before;
