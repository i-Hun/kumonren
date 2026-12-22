-- A test replaces the approvers without the rules of the module.
update approvals.request
set approvers = $2
where request_id = $1;
