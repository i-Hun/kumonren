update approvals.request
set expires_at = created_at
where request_id = $1;
