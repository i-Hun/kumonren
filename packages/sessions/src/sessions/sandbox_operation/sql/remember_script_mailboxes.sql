-- Called in the journal transaction under the live claim lock. A wait can
-- release the stored sandbox name, so remember the binding before it can.
insert into sessions.script_mailbox (turn_id, sandbox_name, mailbox_path)
select t.turn_id, t.sandbox_name, mailboxes.path
from sessions.turn t
cross join unnest($2::text[]) as mailboxes(path)
where t.turn_id = $1 and t.sandbox_name <> ''
on conflict (turn_id, sandbox_name, mailbox_path) do nothing;
