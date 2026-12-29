update delegation.consultation
set deadline = clock_timestamp()
where target = $1 and answered_at is null and deadline > clock_timestamp();
