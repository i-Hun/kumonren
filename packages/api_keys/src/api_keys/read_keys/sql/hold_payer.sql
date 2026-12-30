-- Prevent key revocation or removal of the session's payer through the decision.
select k.id
from api_keys.session s
join api_keys.program_key k on k.id = s.key_id
where s.session_id = $1
for share of s, k nowait;
