-- The indexed range bounds a request family. Its ids start with $1.
select output
from models.answer
where request_id >= $1 and request_id < $2
  and starts_with(request_id, $1)
  and model = $3 and input_digest = $4
order by created_at desc, request_id desc
limit 1;
