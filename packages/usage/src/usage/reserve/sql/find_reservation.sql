-- A replay is explained by the reservation stored under this request id. Its
-- turn limit is not stored, so only the fields that were written are compared.
select
  turn_id,
  account,
  period,
  route,
  request_digest,
  price_version,
  maximum_micro
from usage.reservation
where request_id = $1;
