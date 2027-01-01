-- Only a mention that has not been handled can enter the inbox.
insert into mattermost.pushed_mention (
  request_id, room_id, root_id, topic_id, reply_id, parent_id, sender_id,
  body, written_ms, telegram, files
)
select $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11
where not exists (
    select 1 from mattermost.post
    where post_id = $1
      and surface = case when $10 then 'telegram' else 'slack' end
  )
  and $9 >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400000
on conflict (request_id) do nothing;
