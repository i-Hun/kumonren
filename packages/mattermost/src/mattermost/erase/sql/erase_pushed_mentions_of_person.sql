delete from mattermost.pushed_mention m
using mattermost.account a
where m.sender_id = a.mattermost_user_id
  and a.surface = case when m.telegram then 'telegram' else 'slack' end
  and a.person_id = $1;
