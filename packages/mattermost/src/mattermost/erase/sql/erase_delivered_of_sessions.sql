-- The delivered texts of the posts that became messages of these conversations.
delete from mattermost.delivered_post d
using mattermost.post p
where d.post_id = p.post_id
  and d.surface = p.surface
  and p.session_id = any($1::text[]);
