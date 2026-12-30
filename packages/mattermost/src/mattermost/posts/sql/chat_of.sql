-- The linked account of a person on a chat and the direct channel that it wrote
-- in last.
-- A thread `<channel>:<thread>` counts as its channel. A thread of a shared
-- channel is no direct channel: nothing personal goes there.
select
  a.mattermost_user_id,
  split_part(p.channel_id, ':', 1) as channel_id,
  (extract(epoch from p.created_at) * 1000)::bigint as wrote_ms
from mattermost.account a
join mattermost.post p
  on p.surface = a.surface and p.mattermost_user_id = a.mattermost_user_id
where a.surface = $1 and a.person_id = $2
  and not exists (
    select from mattermost.room r
    where r.surface = a.surface and r.room_id = split_part(p.channel_id, ':', 1)
  )
order by p.created_at desc
limit 1;
