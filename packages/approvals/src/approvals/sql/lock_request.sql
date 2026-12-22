-- The row lock orders every change of one request. Nothing else is read here:
-- this statement may read the clock before it waits for the lock.
select request_id
from approvals.request
where request_id = $1
for update;
