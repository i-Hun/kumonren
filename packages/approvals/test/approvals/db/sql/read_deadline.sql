-- The deadline as text: a test only compares it with itself.
select expires_at::text as deadline
from approvals.request
where request_id = $1;
