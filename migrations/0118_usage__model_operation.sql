-- Owner: packages/usage. Group all reservation attempts of a logical request,
-- including retries and a possible spare. No message text or provider secrets.
create table usage.model_operation (
  request_id text primary key,
  scope text not null,
  purpose text not null,
  source text not null,
  model text not null,
  created_at timestamptz not null default clock_timestamp()
);
create index model_operation_recent on usage.model_operation (scope, created_at desc);
create index reservation_operation on usage.reservation
  ((split_part(request_id, '/', 1) || '/' || split_part(request_id, '/', 2)));
