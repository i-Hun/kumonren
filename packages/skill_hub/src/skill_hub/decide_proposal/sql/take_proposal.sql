-- The rules decided already; the condition only protects the row from a defect
-- in them.
update skill_hub.proposal
set version = $2, decided_by = $3, decided_at = clock_timestamp()
where id = $1 and decided_by is null;
