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
  case engine.audience, where {
    ports.PersonalRecords, domain.InAgent(_)
    | ports.AllRecords, domain.InAgent(_)
    -> store.by_words(person, where, text, True, limit)
    ports.PersonalRecords, domain.InTeam(_) ->
      store.by_words(person, where, text, False, limit)
    ports.PersonalRecords, domain.Everywhere
    | ports.PersonalRecords, domain.PersonalOnly
    -> by_engine(store, engine, person, domain.PersonalOnly, text, limit)
    ports.AllRecords, domain.Everywhere
    | ports.AllRecords, domain.PersonalOnly
    | ports.AllRecords, domain.InTeam(_)
    -> by_engine(store, engine, person, where, text, limit)
  }
}

fn by_engine(
  store: ports.SearchStore,
  engine: ports.Engine,
  person: String,
  where: domain.Where,
  text: String,
  limit: Int,
) -> Result(List(domain.Record), ports.StoreError) {
  use scopes <- result.try(store.scopes(person, where))
  case
    recall_ids(store, engine, ports.Query(text:, scopes:, limit: candidates))
  {
    Error(RecallFailed(_))
      | Error(NotReady)
      if engine.audience == ports.PersonalRecords
    -> store.by_words(person, where, text, False, limit)
    Error(NotReady) -> Error(ports.Refused(domain.IndexNotReady))
    Error(StateFailed(error)) -> Error(error)
    Error(RecallFailed(error)) -> Error(ports.engine_failed(engine, error))
    Ok(ids) -> {
      use records <- result.map(store.read(person, where, ids))
      list.unique(ids)
      |> list.filter_map(fn(id) {
        list.find(records, fn(record) { record.record_id == id })
      })
      |> list.take(limit)
    }
  }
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

type RecallError {
  NotReady
  RecallFailed(ports.EngineError)
  StateFailed(ports.StoreError)
}

fn recall_ids(
  store: ports.SearchStore,
  engine: ports.Engine,
  query: ports.Query,
) -> Result(List(String), RecallError) {
  use _ <- result.try(ready(store, engine))
  use ids <- result.try(result.map_error(engine.search(query), RecallFailed))
  // A build that began meanwhile emptied the index under the engine.
  use _ <- result.try(ready(store, engine))
  Ok(ids)
}

fn ready(
  store: ports.SearchStore,
  engine: ports.Engine,
) -> Result(Nil, RecallError) {
  use state <- result.try(result.map_error(store.state(), StateFailed))
  case
    state == ports.IndexState(engine: Some(engine.name), stage: domain.Ready)
  {
    True -> Ok(Nil)
    False -> Error(NotReady)
  }
}
