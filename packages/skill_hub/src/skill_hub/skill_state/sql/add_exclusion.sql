insert into skill_hub.curator_exclusion (scope, name, excluded_by)
values ($1, $2, $3)
on conflict (scope, name) do nothing;
