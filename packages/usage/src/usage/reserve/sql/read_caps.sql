-- The limits of the shares with what their reservations hold, this one too. The
-- totals are locked since the shares were written. The limits are not: a change
-- of a limit reads no total, so whatever the timing, it is the same as if it
-- came before or after the whole reservation.
select c.account, c.limit_micro, t.used_micro
from usage.cap c
join usage.share_total t on t.account = c.account and t.period = c.period
where c.account = any($1::text[]) and c.period = $2
order by c.account;
