-- Allows a channel, or changes its team. A repeat keeps the time of the yes.
update mattermost.room
set
  allowed_since_ms = coalesce(
    allowed_since_ms,
    (extract(epoch from clock_timestamp()) * 1000)::bigint),
  team_id = nullif($2, '')
where room_id = $1 and present
returning room_id;
