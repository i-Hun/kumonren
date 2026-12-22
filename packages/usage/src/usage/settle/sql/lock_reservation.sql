-- The row lock orders every change of one reservation. The state is read in
-- this statement, not together with a lock on a budget, so it is current.
select turn_id, account, period, maximum_micro, state
from usage.reservation
where request_id = $1
for update;
