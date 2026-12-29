-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- Only new messages from an authenticated personal browser chat carry this
-- evidence. The byte length excludes the names of any attached files.
-- Keep the target at receipt: Stop and failure may requeue a correction.
alter table sessions.message
  add column personal_author text,
  add column personal_input_bytes integer,
  add column personal_target_turn text,
  add constraint personal_chat_input check (
    (personal_author is null and personal_input_bytes is null and personal_target_turn is null)
    or (personal_author is not null and personal_input_bytes is not null
        and not automated
        and personal_input_bytes between 0 and octet_length(body))
  );
