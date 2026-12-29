-- A card has one disk for all its attempts, so a repeat changes nothing.
insert into tasks.card_disk (name, board_id, task_id)
values ($1, $2, $3)
on conflict do nothing;
