-- How long the lease still lasts, and which version of the row says so.
select
  floor(extract(epoch from lease_expires_at - clock_timestamp()) * 1000)::bigint
    as milliseconds,
  ctid::text as version
from sessions.turn
where turn_id = $1 and lease_expires_at is not null;
