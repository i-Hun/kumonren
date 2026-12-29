delete from mattermost.telegram_recent
where room_id = $1 and post_id in (
  select post_id from mattermost.telegram_recent
  where room_id = $1 and topic_id = $2 and root_id = $3
  order by written_ms desc, post_id desc offset 100
);
