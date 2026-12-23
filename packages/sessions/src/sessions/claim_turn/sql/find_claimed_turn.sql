-- A superseded key is still a request, never a fresh claim.
select r.turn_id, t.sandbox_name
from sessions.claim_request r
join sessions.turn t on t.turn_id = r.turn_id
where r.claim_key = $1;
