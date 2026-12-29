-- Every limit of a person or a team.
select account, period, limit_micro
from usage.cap
order by account, period;
