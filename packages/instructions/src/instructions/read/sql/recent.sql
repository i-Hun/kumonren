select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1
order by number desc
limit 50
