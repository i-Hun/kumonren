-- Owner: packages/usage. Applied migrations are never edited; add a new file.

-- Both are parts of input_tokens: what the provider read from its prompt cache
-- and what it wrote into it. Each has its own price on the route.
alter table usage.charge
  add column cached_input_tokens bigint not null default 0,
  add column cache_write_tokens bigint not null default 0,
  add constraint charge_cache_within_input check (
    cached_input_tokens >= 0
    and cache_write_tokens >= 0
    and cached_input_tokens + cache_write_tokens <= input_tokens
  );
