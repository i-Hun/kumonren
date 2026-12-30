//// The search engine port and the types exchanged with memory's adapters.

import gleam/option.{type Option}
import memory/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. The same call may be sent again.
  StoreUnavailable(detail: String)
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// A record that a person names, by the path under which they name it.
pub type Named {
  Named(person: String, place: domain.Place, record_id: String)
}

/// `copy_id` becomes the id of the copy, unless the team has one already.
pub type NewShare {
  NewShare(person: String, record_id: String, team: String, copy_id: String)
}

/// The id of the copy that the team has now.
pub type Copy {
  Copy(record_id: String, step: domain.Step)
}

/// One record as an engine keeps it. `scope` is `person/ID` or `team/NAME`.
pub type Document {
  Document(record_id: String, scope: String, text: String)
}

/// `scopes` are the only ones whose documents may be in the answer. None at all
/// means no answer.
pub type Query {
  Query(text: String, scopes: List(String), limit: Int)
}

/// The detail holds no text of a record, no query and no key.
pub type EngineError {
  /// Not done, or unknown. The same call may be sent again.
  EngineUnavailable(detail: String)
  /// The engine refuses or is not set up as we need it.
  EngineDefect(detail: String)
  /// Only from `put`: the engine will never take one of these documents. Nothing
  /// else is wrong with it.
  DocumentRefused(detail: String)
}

/// Which records and questions the engine may receive.
pub type Audience {
  AllRecords
  PersonalRecords
}

/// A search engine. It finds, and it decides nothing about rights: its index is
/// derived from the records and it answers with ids only. Every function may be
/// repeated. `test/memory/engine_contract` checks an engine.
pub type Engine {
  Engine(
    /// Written beside the index, so that no other engine takes it for its own.
    name: String,
    audience: Audience,
    /// A document with a known id replaces the old one.
    put: fn(List(Document)) -> Result(Nil, EngineError),
    /// Ids that are not there are no error.
    remove: fn(List(String)) -> Result(Nil, EngineError),
    /// Ids without duplicates, the best first.
    search: fn(Query) -> Result(List(String), EngineError),
    /// Leaves an empty index that takes documents.
    clear: fn() -> Result(Nil, EngineError),
  )
}

/// The error of an engine as one of the store, with the name of the engine.
pub fn engine_failed(engine: Engine, error: EngineError) -> StoreError {
  let name = "engine " <> engine.name <> ": "
  case error {
    EngineUnavailable(detail:) -> StoreUnavailable(detail: name <> detail)
    EngineDefect(detail:) | DocumentRefused(detail:) ->
      StoreDefect(detail: name <> detail)
  }
}

/// `engine` is the name of the engine that has the index.
pub type IndexState {
  IndexState(engine: Option(String), stage: domain.Stage)
}

/// The right to work on the index, for one holder at a time.
pub type Lease {
  Lease(holder: String, state: IndexState)
}

/// Whether the lease was still held when a step was asked for. Nothing was done
/// when it was lost.
pub type Hold {
  Held
  Lost
}

/// A record whose entry is out of date. `document` is `None` when the record is
/// gone.
pub type Change {
  Change(record_id: String, version: Int, document: Option(Document))
}
