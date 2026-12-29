-- The newest entries of one target that name this board.
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  extract(epoch from created_at)::bigint as at
from audit.action
where target = $1 and facts ->> 'board' = $2
order by id desc
limit 200;
