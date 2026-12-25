select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1 and number = $2
