-- Adds one microdollar to the settled counter of one budget. A test uses this
-- to make a debit that no record explains.
update usage.budget
set settled_micro = settled_micro + 1
where account = $1 and period = $2;
