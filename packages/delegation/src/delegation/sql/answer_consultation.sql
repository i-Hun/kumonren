update delegation.consultation
set answered_at = clock_timestamp()
where turn_id = $1 and request_id = $2 and digest = $3
  and answered_at is null and deadline > clock_timestamp();
