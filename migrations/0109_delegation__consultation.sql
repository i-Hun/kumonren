-- Content stays in the parent journal and the paid answer store. The receipt
-- binds one logical call to that request, across engines and claims.
create table delegation.consultation (
  request_id text primary key,
  turn_id text not null,
  digest text not null,
  deadline timestamptz not null,
  answered_at timestamptz
);
