-- Adds the maximum of a new reservation to what the budget holds.
update usage.budget
set reserved_micro = reserved_micro + $3
where account = $1 and period = $2;
