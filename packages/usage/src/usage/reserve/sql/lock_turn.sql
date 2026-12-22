-- Creates the turn row on its first reservation and locks it until commit.
insert into usage.turn (turn_id)
values ($1)
on conflict (turn_id) do update set turn_id = excluded.turn_id;
