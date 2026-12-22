-- The rules decided already; the state here only protects the row from a
-- defect in them.
update approvals.request
set state = $2, decided_by = $3, decided_at = clock_timestamp()
where request_id = $1 and state = 'open';
