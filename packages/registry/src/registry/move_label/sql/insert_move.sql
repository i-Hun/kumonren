-- One row is both the new place of the label and the record of the move.
insert into registry.resource_label (
  scope,
  kind,
  name,
  label,
  move,
  version,
  moved_by
)
values ($1, $2, $3, $4, $5, $6, $7);
