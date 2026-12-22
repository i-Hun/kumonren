-- Owner: packages/history. Applied migrations are never edited; add a new file.
create schema history;

-- The row lock of one turn orders its events.
create table history.turn (
  turn_id text primary key,
  last_sequence bigint not null default 0 check (last_sequence >= 0)
);

-- What the model was told, answered and read, in full. `body` is JSON kept as
-- text: jsonb cannot hold the null character that a tool may return.
create table history.event (
  turn_id text not null references history.turn (turn_id),
  sequence bigint not null check (sequence > 0),
  request_key text not null,
  kind text not null
    check (kind in ('system', 'user', 'model_reply', 'tool_result', 'checkpoint')),
  body text not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, sequence),
  constraint event_request_key_once unique (turn_id, request_key)
);

create function history.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'history.event is append-only';
end
$$;

create trigger event_is_append_only
before update or delete or truncate on history.event
for each statement execute function history.refuse_change();
