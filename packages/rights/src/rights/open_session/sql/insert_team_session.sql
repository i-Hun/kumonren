-- As `insert_session.sql`, for a conversation with the agent of a team.
insert into rights.session (session_id, person, name, team)
values ($1, $2, $3, $4)
on conflict do nothing;
