-- A repeat of the call that added the card changes nothing.
insert into tasks.plan_card (task_id, project_id, held)
values ($1, $2, $3)
on conflict (task_id) do nothing;
