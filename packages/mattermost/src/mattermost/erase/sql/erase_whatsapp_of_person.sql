-- The number and the times of the WhatsApp account of this person.
delete from mattermost.whatsapp_chat w
using mattermost.account a
where w.channel_id = a.mattermost_user_id
  and a.surface = 'whatsapp'
  and a.person_id = $1;
