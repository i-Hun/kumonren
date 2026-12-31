-- The delivered texts from the chat account of this person.
delete from mattermost.delivered_post d
using mattermost.account a
where d.user_id = a.mattermost_user_id
  and d.surface = a.surface
  and a.person_id = $1;
