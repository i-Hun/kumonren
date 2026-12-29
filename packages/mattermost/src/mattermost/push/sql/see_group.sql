-- Notice a group without changing its settings.
insert into mattermost.room (room_id, name, private)
values ($1, $2, $3)
on conflict (room_id) do update
set name = excluded.name, private = excluded.private, present = true;
