-- The last report of a turn that its engine still holds wins.
insert into tasks.command_result (turn_id, exit_code, output)
values ($1, $2, $3)
on conflict (turn_id) do update set
  exit_code = excluded.exit_code,
  output = excluded.output;
