-- Owner: packages/skill_hub. Applied migrations are never edited; add a new file.

-- The agent that answers in a conversation, from the turn that opens after
-- `chosen_at`. `scope` and `name` are its record in the registry; which version
-- answers is decided for each turn. A conversation is named by its session.
create table skill_hub.chosen_agent (
  conversation text primary key,
  scope text not null,
  name text not null,
  chosen_at timestamptz not null default clock_timestamp()
);

create trigger chosen_agent_is_append_only
before update or delete or truncate on skill_hub.chosen_agent
for each statement execute function skill_hub.refuse_change();
