select operation_id from sessions.sandbox_operation
where operation_id = $1 and sandbox_name = $2 and action = $3::text
  and turn_id = $4 and claim_number = $5;
