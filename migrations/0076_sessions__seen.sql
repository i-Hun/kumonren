-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- The news of a conversation that its person has seen: the id of a turn that
-- ended, of an approval request or of a question.
alter table sessions.session add column seen_mark text;

-- What was there before the upgrade is not new.
update sessions.session s
set seen_mark = latest.turn_id
from (
  select distinct on (session_id) session_id, turn_id
  from sessions.turn
  where state in ('done', 'failed')
  order by session_id, message_sequence desc
) latest
where latest.session_id = s.session_id;
