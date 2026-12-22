-- Returns the hold and adds the real cost. The cost may be above the maximum;
-- it is recorded as it is, the debit is never cut.
update usage.budget
set reserved_micro = reserved_micro - $3,
    settled_micro = settled_micro + $4
where account = $1 and period = $2;
