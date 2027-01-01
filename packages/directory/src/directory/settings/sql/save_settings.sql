-- No row when somebody else was first: $1 is 0 for settings that are not there
-- yet, and the revision that was read otherwise.
insert into directory.settings (claim, role_groups, allowed_groups)
select $2, $3, $4
where $1::integer = 0
  or exists (select from directory.settings where revision = $1)
on conflict (only_row) do update set
  claim = excluded.claim, role_groups = excluded.role_groups,
  allowed_groups = excluded.allowed_groups,
  revision = nextval('directory.settings_revision'),
  changed_at = clock_timestamp()
where directory.settings.revision = $1
returning revision;
