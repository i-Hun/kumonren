-- A test adds a version to an existing record without the rules of the module.
insert into registry.resource_version (
  scope, kind, name, version, state, body, sha256, author, changed_by
)
values (
  $1, 'skill', 'month-report', $2, $3,
  'x', encode(sha256(convert_to('x', 'UTF8')), 'hex'), 'eve', 'eve'
);
