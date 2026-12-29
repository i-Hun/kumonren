-- A launcher operation can outlive its worker and the turn itself.
select 1 as unconfirmed
from sessions.sandbox_operation
where turn_id = $1 and finished_at is null
limit 1;
