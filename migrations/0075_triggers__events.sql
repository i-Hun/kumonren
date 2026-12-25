-- Owner: packages/triggers. Applied migrations are never edited; add a new file.

-- A trigger may also start when another program sends an event. Its secret is
-- not stored: the hub derives it again from the salt.
alter table triggers.trigger
  add column check_kind text check (check_kind in ('standard', 'signed', 'token')),
  add column check_header text,
  add column salt text,
  add constraint trigger_event check (
    num_nonnulls(check_kind, salt) in (0, 2)
    and (check_kind is null or cron is null)
  );

-- What the program sent, part of the message of the run.
alter table triggers.run add column event text;
