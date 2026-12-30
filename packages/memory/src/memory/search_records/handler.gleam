//// Slice: find records by a question. The engine only proposes ids: which of
//// them the person may see, and what they say, is read afterwards.

import gleam/list
import gleam/option.{Some}
import gleam/result
import memory/domain
import memory/ports
import memory/search_records/postgres
import pog.{type Connection} as _

/// More than anybody gets, because some may be gone or not allowed any more.
const candidates = 50

/// The best first. The person gets only what they may see now.
pub fn handle(
  database: Connection,
  engine: ports.Engine,
  person person: String,
  where where: domain.Where,
  text text: String,
  limit limit: Int,
) -> Result(List(domain.Record), ports.StoreError) {
  use _ <- result.try(
    domain.check_search(text, limit) |> result.map_error(ports.Refused),
  )
  use scopes <- result.try(postgres.scopes(database, person, where))
  use _ <- result.try(ready(database, engine))
  use ids <- result.try(
    engine.search(ports.Query(text:, scopes:, limit: candidates))
    |> result.map_error(ports.engine_failed(engine, _)),
  )
  // A build that began meanwhile emptied the index under the engine.
  use _ <- result.try(ready(database, engine))
  use records <- result.map(postgres.read(database, person, where, ids))
  list.unique(ids)
  |> list.filter_map(fn(id) {
    list.find(records, fn(record) { record.record_id == id })
  })
  |> list.take(limit)
}

/// Without an engine: by the words of the question.
pub fn by_words(
  database: Connection,
  person person: String,
  where where: domain.Where,
  text text: String,
  newest newest: Bool,
  limit limit: Int,
) -> Result(List(domain.Record), ports.StoreError) {
  use _ <- result.try(
    domain.check_search(text, limit) |> result.map_error(ports.Refused),
  )
  postgres.by_words(database, person, where, text, newest, limit)
}

fn ready(
  database: Connection,
  engine: ports.Engine,
) -> Result(Nil, ports.StoreError) {
  use state <- result.try(postgres.state(database))
  case
    state == ports.IndexState(engine: Some(engine.name), stage: domain.Ready)
  {
    True -> Ok(Nil)
    False -> Error(ports.Refused(domain.IndexNotReady))
  }
}
