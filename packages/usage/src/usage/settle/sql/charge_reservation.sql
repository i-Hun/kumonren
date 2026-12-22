-- The debit of one request. Its primary key makes a second debit impossible.
insert into usage.charge (
  request_id,
  model_actual,
  input_tokens,
  output_tokens,
  cost_micro
)
values ($1, $2, $3, $4, $5);
