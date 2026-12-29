-- Called for a newly accepted message only, before its inbox commit.
update sessions.message
set personal_author = $3, personal_input_bytes = $4, personal_target_turn = target_turn_id
where session_id = $1 and sequence = $2 and personal_author is null
returning sequence;
