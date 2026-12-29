-- A replay is explained by the reservation stored under this request id. The
-- limits of the turn are not stored, so only the written fields are compared.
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
