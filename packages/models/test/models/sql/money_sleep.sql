-- How long a turn still sleeps, and whether that ends with this day of UTC.
select
  ceil(extract(epoch from until_at - clock_timestamp()))::int as seconds,
  (until_at - interval '2 seconds' <
    (date_trunc('day', clock_timestamp() at time zone 'UTC') + interval '1 day')
    at time zone 'UTC') as today,
  ceil(extract(epoch from
    (date_trunc('day', clock_timestamp() at time zone 'UTC') + interval '1 day')
    at time zone 'UTC' - clock_timestamp()))::int as left_of_day
from models.park where turn_id = $1;
