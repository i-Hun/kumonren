-- Locks the turn last claimed with this key, if any.
select t.turn_id
from sessions.turn t
where t.claim_key = $1
for update of t;
