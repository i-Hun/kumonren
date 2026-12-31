-- The channels that the bot is in.
select room_id, name, private, allowed_since_ms is not null as allowed, team_id,
  surface, files
from mattermost.room
where present
order by name, room_id;
