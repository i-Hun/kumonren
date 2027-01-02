-- The conversation of a turn.
select session_id from sessions.turn where turn_id = $1;
