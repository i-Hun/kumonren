-- Marks the conversation of a sender in a thread as shared. The first one stays.
insert into mattermost.thread (session_id, room_id, root_id, person_id)
values ($1, $2, $3, $4)
on conflict (room_id, root_id, person_id) do nothing;
