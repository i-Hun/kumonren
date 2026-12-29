-- Owner: packages/memory. Applied migrations are never edited; add a new file.
--
-- The word stems of a record, for the search without a search engine. PostgreSQL
-- keeps them: they change and go with the text. `russian` takes Latin words as
-- English and all others as Russian.
alter table memory.record
  add column words text[] not null
    generated always as (tsvector_to_array(to_tsvector('pg_catalog.russian', text))) stored;
