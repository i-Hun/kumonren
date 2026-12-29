update skill_hub.curator_run
set state = $2,
  report = $3::text::jsonb,
  changes = $4::text::jsonb,
  finished_at = clock_timestamp(),
  undone_at = case when $2 = 'undone' then clock_timestamp() else undone_at end
where id = $1 and state = $5;
