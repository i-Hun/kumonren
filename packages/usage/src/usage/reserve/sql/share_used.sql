-- What the reservations of each share already hold in a period, counted as in
-- turn_used. The triggers of usage.share_total keep it, so this does not read
-- the history.
select account, used_micro
from usage.share_total
where account = any($1::text[]) and period = $2;
