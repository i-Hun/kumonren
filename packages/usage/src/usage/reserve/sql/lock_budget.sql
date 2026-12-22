-- The row lock orders the reservations of one account and period.
select limit_micro, reserved_micro, settled_micro
from usage.budget
where account = $1 and period = $2
for update;
