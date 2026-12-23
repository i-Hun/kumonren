-- Of two changes with one number only the first is written.
insert into skill_hub.access (
  scope,
  name,
  with_scope,
  change,
  given,
  changed_by
)
values ($1, $2, $3, $4, $5, $6)
on conflict (scope, name, with_scope, change) do nothing;
