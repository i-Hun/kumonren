-- The saved answer of one request id, if it was saved.
select
  input_digest,
  model,
  output,
  input_tokens,
  output_tokens
from models.answer
where request_id = $1;
