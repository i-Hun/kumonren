select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1 and written_at at time zone 'utc' <= $2
order by number desc
limit 1
