-- How the attempt ended. The reason and the note are empty unless it blocked.
update tasks.claim
set outcome = $3, block_reason = nullif($4, ''), block_note = nullif($5, '')
where task_id = $1 and claim_no = $2 and outcome is null;
