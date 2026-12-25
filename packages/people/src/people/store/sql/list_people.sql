-- `vouched` counts from the last word of the provider, and means nothing after it
-- refused the person.
select
  id,
  issuer,
  subject,
  name,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted,
  confirmed_at is null as refused,
  coalesce(floor(extract(epoch from clock_timestamp() - confirmed_at))::integer, 0)
    as vouched,
  created_at at time zone 'utc' as created_at
from people.person
order by name, id;
