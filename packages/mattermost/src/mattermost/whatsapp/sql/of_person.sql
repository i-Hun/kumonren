-- What did not arrive at the account that this person linked.
select chat.held, chat.held_ms
from mattermost.account as account
join mattermost.whatsapp_chat as chat
  on chat.channel_id = account.mattermost_user_id
where account.surface = 'whatsapp' and account.person_id = $1
  and chat.held <> '';
