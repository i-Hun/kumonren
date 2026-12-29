-- A null field gives its sentinel: -1, or '-' for the model.
select
  coalesce(curation::int, -1) as curation,
  coalesce(merging::int, -1) as merging,
  coalesce(rebuild::int, -1) as rebuild,
  coalesce(limit_bytes, -1) as limit_bytes,
  coalesce(target_bytes, -1) as target_bytes,
  coalesce(every_hours, -1) as every_hours,
  coalesce(stale_days, -1) as stale_days,
  coalesce(archive_days, -1) as archive_days,
  coalesce(model, '-') as model,
  coalesce(extract(epoch from changed_at)::text, '') as revision
from skill_hub.curator_setting
where owner = $1;
