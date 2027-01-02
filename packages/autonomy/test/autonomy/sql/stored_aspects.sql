select aspect, value
from autonomy.difference
where person = $1
order by aspect;
