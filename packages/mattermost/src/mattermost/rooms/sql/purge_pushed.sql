with mentions as (
  delete from mattermost.pushed_mention
  where $1::boolean or room_id = any($2::text[])
)
delete from mattermost.telegram_recent
where $1::boolean or room_id = any($2::text[]);
