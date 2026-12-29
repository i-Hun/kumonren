-- Only in the transaction that creates the card.
update tasks.task set change_standing = $3
where board_id = $1 and task_id = $2;
