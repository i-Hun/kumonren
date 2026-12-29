-- Creates the history on its first event and locks it until commit.
insert into history.turn (turn_id)
values ($1)
on conflict (turn_id) do update set turn_id = excluded.turn_id
returning last_sequence;
