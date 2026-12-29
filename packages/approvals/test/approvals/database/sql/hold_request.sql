-- A test holds the row, so that another call waits for the lock.
select request_id
from approvals.request
where request_id = $1
for update;
