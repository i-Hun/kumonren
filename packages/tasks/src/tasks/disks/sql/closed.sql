-- The disks of cards that are closed and whose disk is still there.
select d.name, d.board_id, d.task_id
from tasks.card_disk d
join tasks.task t on t.task_id = d.task_id and t.board_id = d.board_id
where t.status in ('done', 'cancelled')
order by d.name;
