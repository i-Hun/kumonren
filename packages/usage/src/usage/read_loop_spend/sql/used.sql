-- Holds and charges of the same loop are counted across budget periods.
select coalesce(sum(used_micro), 0)::bigint as used_micro
from usage.share_total
where account = $1;
