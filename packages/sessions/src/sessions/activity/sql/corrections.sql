-- Every automated message that has joined this turn, read or not.
select session_id, sequence from sessions.message
where target_turn_id = $1 and automated;
