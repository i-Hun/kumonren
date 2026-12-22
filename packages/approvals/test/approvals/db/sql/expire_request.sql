-- A test moves a request far enough into the past to be expired for any
-- allowed time to live.
update approvals.request
set
  created_at = created_at - interval '8 days',
  expires_at = expires_at - interval '8 days'
where request_id = $1;
