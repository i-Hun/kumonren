-- Owner: packages/registry. Applied migrations are never edited; add a new file.

-- A natural key may be reused after erasure. Audit provenance belongs to one
-- lifetime of that key, not to the name or to a timestamp.
alter table registry.resource
  add column resource_id bigint generated always as identity unique;
