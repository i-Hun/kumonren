-- The channels of these conversations. One that is not shared is not in the
-- answer.
select t.session_id, coalesce(r.name, t.room_id) as name
from mattermost.thread t
left join mattermost.room r on r.room_id = t.room_id
where t.session_id = any($1::text[]);
