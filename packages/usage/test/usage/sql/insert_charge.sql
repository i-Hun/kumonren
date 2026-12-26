-- A test writes a charge before its reservation is settled.
insert into usage.charge (
  request_id,
  model_actual,
  input_tokens,
  output_tokens,
  cost_micro
)
values ($1, 'model-1', 10, 20, $2);
