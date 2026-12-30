-- Owner: packages/triggers. Applied migrations are never edited; add a new file.

-- Managed cron definitions have a version independent of their runs or whether
-- they are paused. A resume request must name the version the person saw.
alter table triggers.trigger add column definition_version bigint
  check (definition_version is null or (definition_version > 0 and cron is not null));
