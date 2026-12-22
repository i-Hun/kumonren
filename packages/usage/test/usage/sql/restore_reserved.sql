-- Puts the reserved counter of one budget back, at the end of the drift test.
update usage.budget
set reserved_micro = $3
where account = $1 and period = $2;
