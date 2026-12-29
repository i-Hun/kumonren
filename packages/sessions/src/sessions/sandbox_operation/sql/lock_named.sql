-- The sessions of a sandbox name. Holding them, no message opens a turn there.
select session_id from sessions.session where sandbox_name = $1 for update;
