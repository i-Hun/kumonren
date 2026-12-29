-- A test writes a decision without the rules of the module.
update approvals.request
set state = $2, decided_by = $3, decided_at = clock_timestamp()
where request_id = $1;
