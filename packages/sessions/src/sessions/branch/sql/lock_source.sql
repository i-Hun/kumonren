-- Serialize copying with accepts, corrections, completion, undo and settings.
select session_id from sessions.session where session_id = $1 for update;
