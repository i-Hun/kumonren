-- Finish and withdrawal cannot close this command until the hub has recorded
-- its own hold. If either won the race, the command no longer matches.
select operation_id from sessions.sandbox_operation
where operation_id = $1 and sandbox_name = $2 and turn_id = $3
  and claim_number = $4 and action = 'command' and finished_at is null
for update;
