-- When the clock of the zone shows this wall time, both in seconds since 1970.
select extract(epoch from (
  (to_timestamp($1::bigint) at time zone 'UTC') at time zone $2::text
))::bigint as seconds;
