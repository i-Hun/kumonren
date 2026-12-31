-- Owner: packages/skill_hub. A keyed request that one written agent may no
-- longer make. The grant file of the operator still says who may use the key;
-- a row here only takes it away, and counts from the next request.
create table skill_hub.withheld_key (
  key text not null,
  scope text not null,
  name text not null,
  withheld_at timestamptz not null default clock_timestamp(),
  primary key (scope, name, key)
);
