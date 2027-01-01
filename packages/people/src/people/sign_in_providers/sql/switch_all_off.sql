-- One that was turned off or removed after the backup must not let anybody in.
update people.sign_in_provider set
  enabled = false, revision = nextval('people.provider_revision'),
  changed_at = clock_timestamp()
where enabled
returning name;
