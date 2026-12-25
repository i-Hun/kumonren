-- Letting a person in brings back nothing: the provider has to vouch anew. No row
-- when it is so already, or when there is no such person.
update people.person
set
  disabled_at = case when $2 then clock_timestamp() end,
  admitted_at = case
    when $2 then admitted_at
    else coalesce(admitted_at, clock_timestamp())
  end,
  confirmed_at = null
where id = $1
  and case
    when $2 then disabled_at is null
    else disabled_at is not null or admitted_at is null
  end
returning id;
