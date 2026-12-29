-- Owner: packages/models. When a route was passed over, so that old marks can go.
alter table models.route_skip
  add column created_at timestamptz not null default clock_timestamp();

create index route_skip_by_age on models.route_skip (created_at);
-- A refusal cools a model, no longer a whole credential.
delete from models.cooldown where quota like 'quota:%';

create index refused_send_by_age on models.refused_send (created_at);
