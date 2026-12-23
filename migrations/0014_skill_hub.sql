-- Owner: packages/skill_hub. Applied migrations are never edited; add a new file.
create schema skill_hub;

-- A text that passed the check, by its digest: what the registry publishes and
-- what may be used is looked up here. The digest names the text, so a row stays
-- true whatever happens to the version, and later rules do not change it.
create table skill_hub.card (
  sha256 text primary key check (sha256 ~ '^[0-9a-f]{64}$'),
  name text not null,
  description text not null,
  checked_at timestamptz not null default clock_timestamp()
);

create function skill_hub.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'skill_hub.% is append-only', tg_table_name;
end
$$;

create trigger card_is_append_only
before update or delete or truncate on skill_hub.card
for each statement execute function skill_hub.refuse_change();
