insert into usage.model_operation (scope, purpose, request_id, source, model)
values ($1, $2, $3, $4, $5) on conflict (request_id) do nothing;
