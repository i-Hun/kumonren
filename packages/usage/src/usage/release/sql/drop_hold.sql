-- Returns the hold of a reservation that is not sent.
update usage.budget
set reserved_micro = reserved_micro - $3
where account = $1 and period = $2;
