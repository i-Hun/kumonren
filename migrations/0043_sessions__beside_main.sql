-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- A conversation that starts while another one of the same person works on their
-- disk gets a sandbox of this turn alone, as a turn of a team does (0027).

-- How many other turns work so beside the disk with this name. A turn that
-- waits for a person has no live lease and does not count.
create function sessions.turns_beside(main_sandbox text, except_turn text)
returns bigint language sql stable as $$
  select count(*)
  from sessions.turn t
  join sessions.session s on s.session_id = t.session_id
  where t.state = 'running'
    and t.sandbox_name = sessions.turn_sandbox(t.turn_id)
    and t.sandbox_removed_at is null
    and t.lease_expires_at > clock_timestamp()
    and t.turn_id <> except_turn
    and s.sandbox_name = main_sandbox
$$;

-- Whether a conversation has run a command on the disk of its person: then its
-- files may be there, and it waits for the disk.
create index command_of_turn on sessions.sandbox_operation (turn_id)
  where action = 'command';
