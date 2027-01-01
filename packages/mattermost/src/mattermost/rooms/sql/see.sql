-- A channel of a chat that the bot is a member of.
insert into mattermost.room (room_id, name, private, surface)
values ($1, $2, $3, $4)
on conflict (room_id) do update
set name = excluded.name, private = excluded.private, present = true
where room.surface = excluded.surface
  and (room.name, room.private, room.present)
    is distinct from (excluded.name, excluded.private, true);
