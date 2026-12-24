-- Every question that could still permit an action, locked until commit.
select request_id
from approvals.request
where state in ('open', 'approved')
order by created_at, request_id
for update;
