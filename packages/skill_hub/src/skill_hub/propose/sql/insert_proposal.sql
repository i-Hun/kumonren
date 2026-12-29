-- The same id a second time writes nothing.
insert into skill_hub.proposal (
  id,
  scope,
  name,
  from_scope,
  base,
  body,
  sha256,
  note,
  proposed_by
)
values ($1, $2, $3, $4, $5, $6, $7, $8, $9)
on conflict (id) do nothing;
