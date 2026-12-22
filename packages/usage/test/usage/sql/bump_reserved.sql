-- Adds one microdollar to the reserved counter of one budget. A test uses this
-- to make a hold that no record explains.
update usage.budget
set reserved_micro = reserved_micro + 1
where account = $1 and period = $2;
