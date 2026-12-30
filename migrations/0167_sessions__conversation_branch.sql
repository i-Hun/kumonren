-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- Copied text is readable history, not work in the inbox. A reply can sit
-- after a correction, and the last user message need not have a reply.
alter table sessions.message
  drop constraint message_delivery_check,
  add column copied_answer text,
  add constraint message_delivery_check
    check (delivery in ('next', 'current', 'cancelled', 'copied')),
  add constraint copied_message_has_no_delivery check (
    (delivery = 'copied' and target_turn_id is null and journal_key is null
      and not turn_only and not offered and not automated and personal_author is null)
    or (delivery <> 'copied' and copied_answer is null)
  );

-- The answer is public after the last correction that reached its turn, not
-- after a later queued message. Keep the opening sequence as its address.
create view sessions.delivered_reply as
select t.session_id, t.message_sequence, t.turn_id, a.body,
       coalesce(correction.sequence, t.message_sequence) as after_sequence
from sessions.turn t
join sessions.answer a on a.turn_id = t.turn_id
left join lateral (
  select c.sequence from sessions.message c
  where c.target_turn_id = t.turn_id and c.journal_key is not null and not c.turn_only
  order by coalesce(c.position, c.sequence) desc limit 1
) correction on true
where t.state = 'done' and t.undone_by is null;

-- An erased destination must not remain addressable by a request key. Erasing
-- the source only removes the receipt, not an independent destination.
create table sessions.branch_request (
  source_id text not null references sessions.session on delete cascade,
  request_key text not null,
  sequence bigint not null,
  assistant boolean not null,
  destination_id text not null unique references sessions.session on delete cascade,
  name text not null,
  primary key (source_id, request_key)
);
