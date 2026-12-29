-- Explains a refusal, so it takes no lock.
select limit_micro, reserved_micro, settled_micro
from usage.budget
where account = $1 and period = $2;
