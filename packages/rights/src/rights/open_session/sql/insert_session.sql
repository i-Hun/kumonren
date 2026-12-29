-- The person has this name already, or somebody has this id: nothing is
-- written.
insert into rights.session (session_id, person, name)
values ($1, $2, $3)
on conflict do nothing;
