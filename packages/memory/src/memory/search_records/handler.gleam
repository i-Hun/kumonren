//// Slice: find records by a question. The engine only proposes ids: which of
//// them the person may see, and what they say, is read afterwards.

import gleam/list
import gleam/option.{Some}
import gleam/result
import memory/domain
import memory/ports

/// More than anybody gets, because some may be gone or not allowed any more.
const candidates = 50

/// The best first. The person gets only what they may see now.
pub fn handle(
  store: ports.SearchStore,
  engine: ports.Engine,
  person person: String,
  where where: domain.Where,
  text text: String,
  limit limit: Int,
) -> Result(List(domain.Record), ports.StoreError) {
  use _ <- result.try(
    domain.check_search(text, limit) |> result.map_error(ports.Refused),
  )
  use scopes <- result.try(store.scopes(person, where))
  use _ <- result.try(ready(store, engine))
  use ids <- result.try(
    engine.search(ports.Query(text:, scopes:, limit: candidates))
    |> result.map_error(ports.engine_failed(engine, _)),
  )
  // A build that began meanwhile emptied the index under the engine.
  use _ <- result.try(ready(store, engine))
  use records <- result.map(store.read(person, where, ids))
  list.unique(ids)
  |> list.filter_map(fn(id) {
    list.find(records, fn(record) { record.record_id == id })
  })
  |> list.take(limit)
}

/// Without an engine: by the words of the question.
pub fn by_words(
  store: ports.SearchStore,
  person person: String,
  where where: domain.Where,
  text text: String,
  newest newest: Bool,
  limit limit: Int,
) -> Result(List(domain.Record), ports.StoreError) {
  use _ <- result.try(
    domain.check_search(text, limit) |> result.map_error(ports.Refused),
  )
  store.by_words(person, where, text, newest, limit)
}

fn ready(
  store: ports.SearchStore,
  engine: ports.Engine,
) -> Result(Nil, ports.StoreError) {
  use state <- result.try(store.state())
  case
    state == ports.IndexState(engine: Some(engine.name), stage: domain.Ready)
  {
    True -> Ok(Nil)
    False -> Error(ports.Refused(domain.IndexNotReady))
  }
}
