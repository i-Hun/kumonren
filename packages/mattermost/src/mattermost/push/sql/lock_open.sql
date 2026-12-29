-- Sharing is locked before the room, like room configuration writes. The room
-- lock also serializes the inserts and trimming of one chat's history.
with setting as materialized (
  select enabled_since_ms from mattermost.sharing
  where only_row and enabled_since_ms <= $2::bigint
  for share
)
select greatest(setting.enabled_since_ms, open.allowed_since_ms) as since_ms
from setting
cross join lateral (
  select r.allowed_since_ms from mattermost.room r
  where r.room_id = $1 and r.present and r.allowed_since_ms <= $2::bigint
    and setting.enabled_since_ms <= $2::bigint
  for no key update
) open;
