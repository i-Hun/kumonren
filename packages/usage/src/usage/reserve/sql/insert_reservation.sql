-- Stores a reservation that is not sent yet. The primary key refuses a second
-- one under the same request id.
insert into usage.reservation (
  request_id,
  turn_id,
  account,
  period,
  route,
  request_digest,
  price_version,
  maximum_micro,
  delegated,
  state
)
values ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'reserved');
