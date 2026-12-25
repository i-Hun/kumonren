-- Owner: packages/sessions. Older sessions acquire the legacy model on use.
alter table sessions.session
  add column model_name text check (model_name <> '');
