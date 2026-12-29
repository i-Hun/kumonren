-- The records that share a word with the question ($2), as the column `words`
-- keeps them, the best first: a word that few of the visible records hold counts
-- more. With $3 the other records follow, the last changed first. No join of two
-- long lists: the time must not depend on what the planner knows of the table.
with asked as materialized (
  select tsvector_to_array(to_tsvector('pg_catalog.russian', $2)) as words
), visible as materialized (
  select r.record_id, r.updated_at,
    array(
      select word from unnest(r.words) as word where word = any(asked.words)
    ) as shared
  from memory.record r cross join asked
  where coalesce(r.team, 'person/' || r.person) = any($1::text[])
), weighed as materialized (
  select word, ln(1 + (select count(*) from visible)::float8 / count(*)) as weight
  from visible cross join unnest(visible.shared) as word
  group by word
), best as materialized (
  select v.record_id, v.updated_at,
    (select sum(weight) from weighed where word = any(v.shared)) as score
  from visible v
  where $3::boolean or cardinality(v.shared) > 0
  order by score desc nulls last, v.updated_at desc, v.record_id
  limit $4
)
select r.record_id, r.person, r.team, r.author, r.source_id, r.turn_id, r.text,
  r.created_at at time zone 'utc' as created_at,
  r.updated_at at time zone 'utc' as updated_at
from best join memory.record r on r.record_id = best.record_id
order by best.score desc nulls last, best.updated_at desc, best.record_id;
