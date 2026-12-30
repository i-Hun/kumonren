-- A message that the chat delivered. A repeated delivery, also of a message
-- that was handled, adds nothing. A further part of a message adds its files,
-- and its text if it has one. The time of a message is after everything that
-- was read of its channel, or a late delivery would never be read. A message
-- with `$6` above 0 is read that many milliseconds after its last part.
with given as (
  select
    (extract(epoch from clock_timestamp()) * 1000)::bigint as now_ms
)
insert into mattermost.delivered_post as kept
  (post_id, channel_id, user_id, message, files, received_ms, settles_ms,
    surface)
select $1, $2, $3, $4, $5,
  greatest(
    given.now_ms,
    coalesce(
      (select cursor_ms from mattermost.channel
        where surface = $7 and channel_id = $2), 0) + 1,
    coalesce(
      (select max(received_ms) from mattermost.delivered_post
        where surface = $7 and channel_id = $2),
      0) + 1),
  case when $6::int > 0 then given.now_ms + $6::int else 0 end,
  $7
from given
where not exists (
  select 1 from mattermost.post where post_id = $1 and surface = $7)
on conflict (surface, post_id) do update set
  message = coalesce(nullif(excluded.message, ''), kept.message),
  files = (kept.files::jsonb || excluded.files::jsonb)::text,
  -- A message that was read already is not hidden again.
  settles_ms = case
    when kept.settles_ms > (select now_ms from given) then excluded.settles_ms
    else 0
  end
where not kept.files::jsonb @> excluded.files::jsonb;
