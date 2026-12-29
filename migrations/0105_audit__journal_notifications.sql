-- Owner: packages/audit. Applied migrations are never edited; add a new file.

-- Only the sequenced turn journal advances the positions that streams read.
-- A whole batch commits with one empty hint, never the turn id or its facts.
create function audit.notify_journal() returns trigger language plpgsql as $$
begin
  notify kumonren_journal;
  return null;
end
$$;

create trigger journal_appended
after insert on audit.event
for each row execute function audit.notify_journal();
