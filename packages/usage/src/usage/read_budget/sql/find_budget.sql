-- The budget as the hub shows it.
select limit_micro, reserved_micro, settled_micro
from usage.budget
where account = $1 and period = $2;
