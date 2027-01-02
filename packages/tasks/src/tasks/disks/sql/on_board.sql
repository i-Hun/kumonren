-- The card of this board that has the disk.
select task_id from tasks.card_disk where board_id = $1 and name = $2;
