-- -1, or '-' for the model, stores null.
insert into skill_hub.curator_setting (
  owner, curation, merging, rebuild, limit_bytes, target_bytes, every_hours,
  stale_days, archive_days, model, changed_by
)
values (
  $1,
  nullif($2::int, -1)::int::boolean,
  nullif($3::int, -1)::int::boolean,
  nullif($4::int, -1)::int::boolean,
  nullif($5::int, -1),
  nullif($6::int, -1),
  nullif($7::int, -1),
  nullif($8::int, -1),
  nullif($9::int, -1),
  nullif($10::text, '-'),
  $11
)
on conflict (owner) do update set
  curation = excluded.curation,
  merging = excluded.merging,
  rebuild = excluded.rebuild,
  limit_bytes = excluded.limit_bytes,
  target_bytes = excluded.target_bytes,
  every_hours = excluded.every_hours,
  stale_days = excluded.stale_days,
  archive_days = excluded.archive_days,
  model = excluded.model,
  changed_by = excluded.changed_by,
  changed_at = clock_timestamp()
where (
  curator_setting.curation, curator_setting.merging, curator_setting.rebuild,
  curator_setting.limit_bytes, curator_setting.target_bytes, curator_setting.every_hours,
  curator_setting.stale_days, curator_setting.archive_days, curator_setting.model
) is distinct from (
  excluded.curation, excluded.merging, excluded.rebuild,
  excluded.limit_bytes, excluded.target_bytes, excluded.every_hours,
  excluded.stale_days, excluded.archive_days, excluded.model
);
