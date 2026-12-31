-- Threads where a team's scheduled and card output may be posted. Empty until an
-- administrator adds one; permission to answer mentions is separate.
create table mattermost.destination (
  id text primary key,
  surface text not null,
  room_id text not null,
  root_id text not null,
  team_id text not null,
  added_by text not null,
  created_at timestamptz not null default clock_timestamp(),
  unique (surface, room_id, root_id, team_id)
);
