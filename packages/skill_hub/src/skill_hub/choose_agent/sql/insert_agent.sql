-- A conversation has one agent for good.
insert into skill_hub.chosen_agent (conversation, scope, name)
values ($1, $2, $3)
on conflict (conversation) do nothing;
