-- Owner: packages/registry. Applied migrations are never edited; add a new file.
-- A version is still never changed. Erasure deletes all that a person has in
-- their own scope (ADR-0103).

drop trigger version_is_never_removed on registry.resource_version;

create trigger version_is_never_removed
before truncate on registry.resource_version
for each statement execute function registry.refuse_change();

drop trigger label_is_append_only on registry.resource_label;

create trigger label_is_append_only
before update or truncate on registry.resource_label
for each statement execute function registry.refuse_change();
