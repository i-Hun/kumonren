-- A test sets the state of one reservation, e.g. to show a settled reservation
-- that has no charge.
update usage.reservation
set state = $2
where request_id = $1;
