-- Owner: packages/history. Applied migrations are never edited; add a new file.

-- A call is marked before it starts, so a crash leaves a call that may have run
-- apart from one that did not. A held call did nothing and waits for a person.
alter table history.event
  drop constraint event_kind_check,
  add constraint event_kind_check check (kind in (
    'system', 'user', 'model_reply', 'tool_result', 'checkpoint',
    'call_started', 'call_held'
  ));
