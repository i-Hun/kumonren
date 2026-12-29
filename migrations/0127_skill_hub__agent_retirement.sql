-- Owner: packages/skill_hub. A retired agent takes no new turn.
-- Each decision is kept, the latest one holds.
create table skill_hub.agent_retirement (
  scope text not null,
  name text not null,
  revision bigint not null check (revision > 0),
  retired boolean not null,
  actor text not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (scope, name, revision)
);

-- Erasure deletes the decisions of the own agents of a person.
create trigger retirement_is_append_only
before update or truncate on skill_hub.agent_retirement
for each statement execute function skill_hub.refuse_change();
