-- Compare the exact instant before and after a repeated finish or acceptance.
select coalesce(completed_at::text, '') as completed_at
from tasks.task
where task_id = $1;
