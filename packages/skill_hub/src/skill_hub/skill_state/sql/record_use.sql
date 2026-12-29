insert into skill_hub.skill_use (scope, name)
values ($1, $2)
on conflict (scope, name) do update
set last_used_at = clock_timestamp(), uses = skill_hub.skill_use.uses + 1;
