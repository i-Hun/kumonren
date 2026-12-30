-- Use the scheduler's trigger lock, in the same order for shared work.
select r.trigger_id, r.slot
from unnest($1::text[], $2::bigint[]) as opening(session_id, sequence)
join triggers.run r using (session_id)
join triggers.conversation_loop l on l.trigger_id = r.trigger_id
join triggers.trigger t on t.id = r.trigger_id
where r.message_sequence = opening.sequence and l.session_id = opening.session_id
order by t.id, r.slot
for update of t;
