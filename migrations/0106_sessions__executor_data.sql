-- Owner: packages/sessions. Executor data belongs to its lead alone. Even
-- unread, it cannot become a new question or be detached from the lead.
alter table sessions.message
  add column turn_only boolean not null default false,
  add constraint executor_data_is_a_correction
    check (not turn_only or (automated and delivery = 'current'));
