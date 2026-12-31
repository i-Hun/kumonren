-- Notice a group without changing its settings.
insert into mattermost.room (room_id, name, private, surface)
values ($1, $2, $3, 'telegram')
on conflict (room_id) do update
set name = excluded.name, private = excluded.private, present = true
where room.surface = excluded.surface;
