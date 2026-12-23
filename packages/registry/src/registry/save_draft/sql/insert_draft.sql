-- Starts the next version as a draft.
insert into registry.resource_version (
  scope,
  kind,
  name,
  version,
  body,
  sha256,
  author,
  changed_by
)
values ($1, $2, $3, $4, $5, $6, $7, $7);
