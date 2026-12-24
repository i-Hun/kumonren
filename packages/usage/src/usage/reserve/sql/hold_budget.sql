-- Adds the maximum of a new reservation to what the budget holds, if it fits
-- under the limit. After a wait for the row the condition sees its new values.
update usage.budget
set reserved_micro = reserved_micro + $3
where account = $1 and period = $2
  and reserved_micro + settled_micro + $3 <= limit_micro
returning account;
