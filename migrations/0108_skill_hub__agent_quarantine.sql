-- Owner: packages/skill_hub. Each decision is also its immutable audit record.
create table skill_hub.agent_quarantine (
  scope text not null,
  name text not null,
  revision bigint not null check (revision > 0),
  quarantined boolean not null,
  actor text not null,
  reason text not null check (length(reason) between 1 and 500),
  changed_at timestamptz not null default clock_timestamp(),
  turns text[] not null,
  cancelled bigint not null check (cancelled >= 0),
  primary key (scope, name, revision)
);

create trigger quarantine_is_append_only
before update or delete or truncate on skill_hub.agent_quarantine
for each statement execute function skill_hub.refuse_change();

create index chosen_agent_by_record on skill_hub.chosen_agent (scope, name);
