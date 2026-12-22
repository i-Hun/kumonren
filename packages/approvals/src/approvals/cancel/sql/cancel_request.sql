-- The decision stays in the row: an approved request may be cancelled too.
update approvals.request
set state = 'cancelled'
where request_id = $1 and state in ('open', 'approved');
