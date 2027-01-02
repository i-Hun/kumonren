-- Owner: packages/models. Edits advance the revision, not the order of addition.
alter table models.provider add column addition_order bigint;

select array(select 'model-provider/' || name from models.provider) as provider_targets \gset
\ir 0212_audit__provider_additions.sql

-- Old rows end at zero. Keep the former name order for providers without
-- history, after those with a known order. New identities start at one.
with ranked as (
  select name, row_number() over (
    order by (:'provider_additions'::jsonb ->> ('model-provider/' || name))::bigint
      nulls last, name
  ) - count(*) over () as position
  from models.provider
)
update models.provider as p set addition_order = ranked.position
from ranked where p.name = ranked.name;

alter table models.provider alter column addition_order set not null;
alter table models.provider alter column addition_order add generated always as identity;
alter table models.provider add unique (addition_order);
