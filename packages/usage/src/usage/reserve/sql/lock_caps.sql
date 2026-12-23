-- The row locks order the reservations of one cap; locks are taken by account.
select account, limit_micro
from usage.cap
where account = any($1::text[]) and period = $2
order by account
for update;
