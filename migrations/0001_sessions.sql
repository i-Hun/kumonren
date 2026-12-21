-- Owner: packages/sessions. Applied migrations are never edited; add a new file.
create schema sessions;

create table sessions.session (
  session_id text primary key,
  last_sequence bigint not null default 0,
  created_at timestamptz not null default now()
);

create table sessions.message (
  session_id text not null references sessions.session (session_id),
  sequence bigint not null check (sequence > 0),
  request_key text not null,
  body text not null,
  created_at timestamptz not null default now(),
  primary key (session_id, sequence),
  constraint message_request_key_once unique (session_id, request_key)
);
