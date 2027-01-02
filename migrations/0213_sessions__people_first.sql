-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- The person for whom the hub sends messages by itself: cards, schedules, the
-- parts of split work. Null until it does, and when nobody is known. A part of
-- split work has the person and the place in the queue of its lead.
alter table sessions.session
  add column person text,
  add column claim_order timestamptz;

-- Null for a turn that a person started. Else whose automated work it is, empty
-- when nobody is known.
--
-- Engines take the running turns in `claim_order`. An automated turn stands a
-- day behind its time, so what a person asks goes first, and still no automated
-- turn waits for ever.
alter table sessions.turn
  add column automated_for text,
  add column claim_order timestamptz not null default now();

update sessions.turn t
set automated_for = case when m.automated then '' end,
    claim_order = t.created_at + case when m.automated then interval '1 day' else interval '0' end
from sessions.message m
where t.state = 'running' and m.session_id = t.session_id and m.sequence = t.message_sequence;

drop index sessions.turn_running;

create index turn_running on sessions.turn (claim_order, created_at, turn_id)
where state = 'running';

create index automated_turn_claimed on sessions.turn (automated_for)
where state = 'running' and claim_key is not null and automated_for <> '';

-- How many automated turns of each person engines work on now. One that waits
-- for an answer or for its helpers has no engine and does not count.
create view sessions.automated_at_work as
select automated_for as person, count(*) as turns
from sessions.turn
where state = 'running' and claim_key is not null and automated_for <> ''
  and waiting_until is null and lease_expires_at > clock_timestamp()
group by automated_for;
