-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- An attachment-only message has a place in copied history, not a file handle.
alter table sessions.message
  add column copied_attachment boolean not null default false,
  add constraint copied_attachment_has_no_body
    check (not copied_attachment or (delivery = 'copied' and body = ''));
