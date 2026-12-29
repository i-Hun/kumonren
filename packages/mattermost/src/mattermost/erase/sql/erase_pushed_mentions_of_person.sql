delete from mattermost.pushed_mention m
using mattermost.account a
where m.sender_id = a.mattermost_user_id and a.person_id = $1;
