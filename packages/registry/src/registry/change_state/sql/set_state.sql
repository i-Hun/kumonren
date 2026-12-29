-- The rules decided already; the earlier state here only protects the row from
-- a defect in them.
update registry.resource_version
set state = $6, changed_by = $7, changed_at = clock_timestamp()
where scope = $1 and kind = $2 and name = $3 and version = $4
  and state = $5;
