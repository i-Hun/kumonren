-- Letting a person in again brings back nothing: the provider has to vouch anew.
update people.person
set
  disabled_at = case when $2 then coalesce(disabled_at, clock_timestamp()) end,
  confirmed_at = null
where id = $1
returning id;
