-- The same text may pass the check many times, also in another scope.
insert into skill_hub.card (sha256, name, description)
values ($1, $2, $3)
on conflict (sha256) do nothing;
