-- The permission to run the action. A repeat is refused by the rules; the
-- state here only protects the row from a defect in them.
update approvals.request
set state = 'used'
where request_id = $1 and state = 'approved';
