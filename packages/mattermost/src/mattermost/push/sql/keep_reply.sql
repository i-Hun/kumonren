-- A sent reply carries the root accepted at intake, even if the original
-- mention has already fallen out of recent history.
with kept as (
  insert into mattermost.telegram_recent (
    room_id, topic_id, root_id, post_id, parent_id, sender_id, author, body, written_ms
  )
  select $1::text, $2::text, $3::text, $4::text::bigint, $5::text::bigint,
    $6::text, $7::text, $8::text, $9::bigint
  where $9 >= greatest(
    $10::bigint,
    (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000
  )
  on conflict (room_id, post_id) do nothing
  returning post_id
)
select exists(select 1 from kept) as kept;
