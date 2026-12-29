-- A test changes the state and leaves the decision as it is.
update approvals.request
set state = $2
where request_id = $1;
