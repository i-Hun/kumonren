-- A page of groups. An empty value asks for nothing. $6 is whether the members
-- are read too.
with page as (
  select id, name, external_id, created_at
  from directory.team_group
  where ($1 = '' or id = $1)
    and ($2 = '' or lower(name) = lower($2))
    and ($3 = '' or external_id = $3)
  order by created_at, id
  offset $4 limit $5
)
select
  page.id,
  page.name,
  coalesce(page.external_id, '') as external_id,
  coalesce(
    case
      when $6 then (
        select string_agg(m.entry_id, ' ' order by m.entry_id)
        from directory.membership m
        where m.group_id = page.id
      )
    end,
    ''
  ) as members
from page
order by page.created_at, page.id;
