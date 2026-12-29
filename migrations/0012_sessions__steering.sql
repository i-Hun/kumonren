-- Owner: packages/sessions. A correction belongs to one turn of this session.
alter table sessions.turn add unique (session_id, turn_id);

alter table sessions.message
  add column target_turn_id text,
  add column journal_key text,
  add foreign key (session_id, target_turn_id) references sessions.turn (session_id, turn_id),
  add check ((delivery = 'current') = (target_turn_id is not null)),
  add check (journal_key is null or delivery = 'current');

create index corrections_by_turn on sessions.message (target_turn_id, sequence)
  where target_turn_id is not null;
