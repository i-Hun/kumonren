-- Take the column in list order. Give the moved card its anchor's sort key,
-- breaking the tie with -1 (before) or 1 (after), and compact the ranks.
with ordered as (
  select task_id, row_number() over (
    order by board_position,
      case when status not in ('done', 'cancelled') then created_at end,
      created_at desc, task_id
  ) as ordinal
  from tasks.task
  where board_id = $1 and (case when board_id like 'person/%' and assignee = 'draft'
    and status in ('todo', 'ready') then 'draft' else status end) = any($2::text[])
), placed as (
  select task_id, row_number() over (
    order by case when task_id = $3 then
      (select ordinal from ordered where task_id = $4)
    else ordinal end,
    case when task_id = $3 then $5::int else 0 end
  ) as position
  from ordered
)
update tasks.task as card
set board_position = placed.position
from placed
where card.task_id = placed.task_id
  and (case when card.board_id like 'person/%' and card.assignee = 'draft'
    and card.status in ('todo', 'ready') then 'draft' else card.status end) = any($2::text[])
  and card.board_position is distinct from placed.position;
