-- The conversation of a sender in a thread.
select session_id from mattermost.thread
where room_id = $1 and root_id = $2 and person_id = $3;
