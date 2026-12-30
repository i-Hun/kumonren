-- Nothing before the floor of a restore is read, also in a new channel.
select greatest(
  coalesce((
    select cursor_ms from mattermost.channel
    where surface = $1 and channel_id = $2), 0),
  coalesce((select floor_ms from mattermost.restored), 0)
) as cursor_ms;
