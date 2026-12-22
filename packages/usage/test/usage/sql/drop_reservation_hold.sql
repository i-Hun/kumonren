-- A test returns the hold of one reservation to its budget, as if the
-- reservation never held it.
update usage.budget
set reserved_micro = reserved_micro - $3
where account = $1 and period = $2;
