-- Serialize with a new decision, withdrawal or use of the same question.
select coalesce(decided_by = $2::text, false) as automatic
from approvals.request
where request_id = $1
for update;
