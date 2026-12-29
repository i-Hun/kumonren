-- Owner: packages/models. Applied migrations are never edited; add a new file.

-- The part of the input that the provider read from its prompt cache and the
-- part that it wrote into it, so that a replay settles the same charge. An
-- answer saved before has neither.
alter table models.answer
  add column cached_input_tokens bigint not null default 0,
  add column cache_write_tokens bigint not null default 0;
