-- Claims, releases and cancellations lock only a card. FOR UPDATE waits for
-- them and returns the latest committed status before we read the column.
select case when board_id like 'person/%' and assignee = 'draft'
  and status in ('todo', 'ready') then 'draft' else status end as status
from tasks.task
where board_id = $1 and task_id in ($2, $3)
for update;
