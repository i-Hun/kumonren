-- Owner: packages/history. Applied migrations are never edited; add a new file.
-- A journal is still never changed. Erasure deletes it whole (ADR-0103).

drop trigger event_is_append_only on history.event;

create trigger event_is_append_only
before update or truncate on history.event
for each statement execute function history.refuse_change();
