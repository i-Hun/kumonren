-- Every move but a claim and a block: no lease and no reason is left.
update tasks.task
set status = $2, lease_until = null, block_reason = null, block_note = null
where task_id = $1;
