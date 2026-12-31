delete from mattermost.telegram_recent r
using mattermost.account a
where r.sender_id = a.mattermost_user_id
  and a.surface = 'telegram'
  and a.person_id = $1;
