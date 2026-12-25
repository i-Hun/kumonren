-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- What the list of conversations shows of a session. `title` is what the
-- person called it; without one the list shows the first line of the first
-- message. A session is hidden from the list while
-- `last_sequence <= removed_through`: a removal hides only the messages that
-- are there, so a new message brings the conversation back, and no race
-- between the two can lose it.
alter table sessions.session
  add column title text,
  add column removed_through bigint not null default 0;
