-- A test moves a label without the rules of the module.
insert into registry.resource_label (
  scope, kind, name, label, move, version, moved_by
)
values ($1, 'skill', 'month-report', 'production', 1, $2, 'eve');
