-- A repeat of the same place for the same team gives the id that it has.
insert into mattermost.destination
  (id, surface, room_id, root_id, team_id, added_by)
values ($1, $2, $3, $4, $5, $6)
on conflict (surface, room_id, root_id, team_id)
do update set surface = excluded.surface
returning id;
