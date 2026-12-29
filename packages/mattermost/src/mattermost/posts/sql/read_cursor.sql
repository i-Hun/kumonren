-- Nothing before the floor of a restore is read, also in a new channel.
select greatest(
  coalesce((select cursor_ms from mattermost.channel where channel_id = $1), 0),
  coalesce((select floor_ms from mattermost.restored), 0)
) as cursor_ms;
