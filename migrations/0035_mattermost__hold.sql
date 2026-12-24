-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- A channel whose first unread post waits until its person may start work. The
-- bot said why once. `seen_ms` is the last post of the channel at that time.
create table mattermost.hold (
  channel_id text primary key,
  reason text not null check (reason in ('sign_in', 'no_answer')),
  seen_ms bigint not null,
  -- When the channel began to wait for this reason.
  since timestamptz not null default clock_timestamp()
);
