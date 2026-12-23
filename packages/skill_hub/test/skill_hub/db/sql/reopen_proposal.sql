update skill_hub.proposal
set version = null, answer = null, decided_by = null, decided_at = null
where id = $1;
