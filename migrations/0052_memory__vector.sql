-- Owner: packages/memory. Applied migrations are never edited; add a new file.
--
-- The index of the engine `postgres`, derived from memory.record. Every build of
-- an index empties it, and only a build of this engine fills it again. No
-- foreign key: a deleted record is removed through memory.index_change, as in
-- every engine.

create table memory.vector (
  record_id text primary key,
  scope text not null,
  -- 384 numbers of 32 bits, big-endian, of unit length. The hub compares them.
  embedding bytea not null check (octet_length(embedding) = 1536)
);

create index vector_in_scope on memory.vector (scope);

-- Numbers do not compress.
alter table memory.vector alter column embedding set storage external;
