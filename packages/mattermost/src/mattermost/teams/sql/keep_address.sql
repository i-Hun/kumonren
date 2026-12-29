-- Where the answers to a chat go. Teams may name another server later.
insert into mattermost.teams_conversation
  (channel_id, conversation_id, service_url)
values ($1, $2, $3)
on conflict (channel_id) do update set service_url = excluded.service_url;
