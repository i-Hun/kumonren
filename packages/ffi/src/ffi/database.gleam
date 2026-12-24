//// The part of the bridge that is about PostgreSQL.

/// Convert only lost sockets that pog 4.1 cannot represent as a QueryError.
@external(erlang, "Elixir.Ffi.Pog", "connected")
pub fn connected(work: fn(c) -> r, run: fn(fn(c) -> r) -> a) -> Result(a, Nil)

@external(erlang, "Elixir.Oban.Migrations.Postgres", "current_version")
pub fn queue_schema_version() -> Int
