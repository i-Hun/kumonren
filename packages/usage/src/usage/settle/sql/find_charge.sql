-- The charge of an earlier settlement, read in its own statement.
select model_actual, input_tokens, output_tokens, cost_micro
from usage.charge
where request_id = $1;
