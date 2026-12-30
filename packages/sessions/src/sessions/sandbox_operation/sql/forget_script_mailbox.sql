-- The launcher verified the mailbox was cleared or its sandbox was absent.
delete from sessions.script_mailbox
where turn_id = $1 and sandbox_name = $2 and mailbox_path = $3;
