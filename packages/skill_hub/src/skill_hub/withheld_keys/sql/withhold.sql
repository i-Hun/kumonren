insert into skill_hub.withheld_key (key, scope, name) values ($1, $2, $3)
on conflict do nothing returning key;
