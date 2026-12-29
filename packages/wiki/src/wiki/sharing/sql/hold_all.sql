-- A backup may show a team what an owner took back since, by a veto, an
-- unlinked page or a changed statement. So every link waits for its owner again.
with cleared as (
  delete from wiki.contribution returning page_id
),
held as (
  update wiki.project_link
  set review = true, processed = 0, lease = '', available_at = clock_timestamp()
  where not review or processed <> 0
    or page_id in (select page_id from cleared)
  returning page_id
)
select count(*)::int as held from held;
