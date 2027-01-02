-- Owner: packages/audit. Included by the provider migration while it holds the
-- provider table lock. Only the last successful addition of each name counts.
\if :{?provider_targets}
with additions as (
  select target, max(id) as added
  from audit.action
  where target = any(:'provider_targets'::text[])
    and name = 'model.provider.added' and outcome = 'done'
  group by target
)
select coalesce(jsonb_object_agg(target, added), '{}') as provider_additions
from additions \gset
\endif
