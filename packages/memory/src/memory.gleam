//// A person owns their records. `share` gives the team an independent copy.
//// Team members can read it; only the sharer and team managers can change it.
//// An index may lag; PostgreSQL decides current visibility.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import memory/adapters
import memory/add_record/handler as add_handler
import memory/correct_record/handler as correct_handler
import memory/delete_record/handler as delete_handler
import memory/domain
import memory/hindsight
import memory/index_store/postgres as index_store
import memory/list_records/handler as list_handler
import memory/list_records/postgres as personal
import memory/list_team_records/handler as list_team_handler
import memory/ports
import memory/postgres_engine as vector_engine
import memory/rebuild_index/handler as rebuild_handler
import memory/search_records/handler as search_handler
import memory/search_records/postgres as search_store
import memory/share_record/handler as share_handler
import memory/text_models
import memory/update_index/handler as update_handler
import pog

/// Whose record it is. `Team` holds the name without `team/`.
pub type Owner {
  Personal(person: String)
  Team(name: String)
}

/// How the record came to be. The author stays the same after a correction.
pub type Origin {
  Written(author: String)
  /// A copy that its author shared. `source_id` is the personal record.
  Shared(author: String, source_id: String)
  /// The agent of the author wrote it for them in this turn.
  ByAgent(author: String, turn_id: String)
}

/// One record with its whole text.
pub type Record {
  Record(
    record_id: String,
    owner: Owner,
    origin: Origin,
    agent: Option(String),
    text: String,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

/// A change that was written now, or was already written.
pub type Outcome {
  Applied
  Repeated
}

/// The copy of a record in a team.
pub type Copy {
  Copy(record_id: String, outcome: Outcome)
}

/// Why nothing was read or written.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  NotFound
  /// The person sees the team record, but neither shared it nor manages the team.
  Denied
  /// The id belongs to other content.
  IdReused
  /// This engine has no complete index. It is being built, or `update_index`
  /// says `NeedsRebuild`.
  IndexNotReady
  /// Only from `remember`: the person deleted what their agent wrote as this id.
  Deleted
  /// The database or the engine gave no answer. The detail is for the log.
  TryAgain(detail: String)
  Failed(detail: String)
}

/// Which records a person searches.
pub type Where {
  /// Default personal records and those of teams the person belongs to.
  Everywhere
  InTeam(name: String)
  /// Only this named personal agent's records. Always searched locally.
  InAgent(name: String)
}

/// What became of one pass over the index.
pub type IndexPass {
  /// The engine will never take these records as they are. Nobody finds them
  /// until they are corrected.
  Updated(refused: List(String))
  /// Somebody else works on the index.
  Busy
  /// The index belongs to another engine, and only `rebuild_index` changes that.
  NeedsRebuild
}

/// A complete index: how many source records there are, and which the engine refused.
pub type Rebuilt {
  Rebuilt(records: Int, refused: List(String))
}

pub type Store =
  ports.Store

/// A search engine and how to reach it.
pub type Engine =
  ports.Engine

/// The records in the database of the hub. Access is read from the tables of
/// people and rights there.
pub fn postgres(database: pog.Connection) -> Store {
  adapters.postgres(database)
}

/// `record_id` is the request key: the same text again is `Repeated`, other
/// content is `IdReused`.
pub fn add(
  store: Store,
  person person: String,
  record_id record_id: String,
  text text: String,
) -> Result(Outcome, Refusal) {
  add_handler.handle(store, person:, record_id:, text:, turn: None, agent: None)
  |> answered(outcome)
}

/// `add` by the agent of the person, for them: the record names the turn.
pub fn remember(
  store: Store,
  person person: String,
  record_id record_id: String,
  turn_id turn_id: String,
  text text: String,
) -> Result(Outcome, Refusal) {
  remember_in(store, person:, record_id:, turn_id:, text:, agent: None)
}

pub fn remember_in(
  store: Store,
  person person: String,
  record_id record_id: String,
  turn_id turn_id: String,
  text text: String,
  agent agent: Option(String),
) -> Result(Outcome, Refusal) {
  add_handler.handle(
    store,
    person:,
    record_id:,
    text:,
    turn: Some(turn_id),
    agent:,
  )
  |> answered(outcome)
}

pub fn check_text(text: String) -> Result(Nil, Refusal) {
  domain.check_text(text)
  |> result.map_error(ports.Refused)
  |> answered(fn(done) { done })
}

/// One direct personal record after a durable (revision, id) cursor.
pub const next_personal = personal.next

/// Every record of the person, oldest first. This is also their export.
pub fn records(
  store: Store,
  person person: String,
) -> Result(List(Record), Refusal) {
  list_handler.handle(store, person) |> answered(list.map(_, record))
}

pub fn team_records(
  store: Store,
  person person: String,
  team team: String,
) -> Result(List(Record), Refusal) {
  list_team_handler.handle(store, person:, team:)
  |> answered(list.map(_, record))
}

pub fn may_change(
  record: Record,
  person person: String,
  manages manages: List(String),
) -> Bool {
  case record.owner {
    Personal(person: owner) -> owner == person
    Team(name:) -> {
      let standing = case list.contains(manages, name) {
        True -> domain.Manager
        False -> domain.PlainMember
      }
      let written = domain.Written(record.origin.author)
      domain.may_change(person, written, standing) |> result.is_ok
    }
  }
}

pub fn correct(
  store: Store,
  person: String,
  team: Option(String),
  record_id record_id: String,
  text text: String,
) -> Result(Nil, Refusal) {
  correct_handler.handle(
    store,
    ports.Named(person:, place: team, record_id:),
    text,
  )
  |> answered(fn(done) { done })
}

/// The text is gone. A team copy of a personal record stays.
pub fn delete(
  store: Store,
  person: String,
  team: Option(String),
  record_id record_id: String,
) -> Result(Nil, Refusal) {
  delete_handler.handle(store, ports.Named(person:, place: team, record_id:))
  |> answered(fn(done) { done })
}

pub fn share(
  store: Store,
  person person: String,
  record_id record_id: String,
  team team: String,
  copy_id copy_id: String,
) -> Result(Copy, Refusal) {
  share_handler.handle(
    store,
    ports.NewShare(person:, record_id:, team:, copy_id:),
  )
  |> answered(fn(copy) { Copy(copy.record_id, outcome(copy.step)) })
}

pub fn hindsight(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
) -> Engine {
  hindsight.engine(url:, key:, audience: ports.AllRecords, timeout_ms:)
}

/// Hindsight restricted to personal records, in its own `kumonren-personal` bank.
pub fn hindsight_personal(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
) -> Engine {
  hindsight.engine(url:, key:, audience: ports.PersonalRecords, timeout_ms:)
}

pub fn postgres_engine(
  database: pog.Connection,
  embeddings_url embeddings_url: String,
  reranker_url reranker_url: String,
  timeout_ms timeout_ms: Int,
) -> Engine {
  vector_engine.engine(
    database,
    text_models.http(embeddings_url, reranker_url),
    timeout_ms:,
  )
}

/// The records that fit the question best, the best first, at most `limit` of
/// 1..20. Rights and texts are those of now, whatever the index still says.
/// With a personal engine, `Everywhere` means only own records. Team searches
/// and personal recall when the engine cannot answer use local word search.
pub fn search(
  database: pog.Connection,
  engine: Engine,
  person person: String,
  where where: Where,
  query query: String,
  limit limit: Int,
) -> Result(List(Record), Refusal) {
  search_store.store(database)
  |> search_handler.handle(engine, person, scoped(where), text: query, limit:)
  |> answered(list.map(_, record))
}

/// `search` by words, without an engine. With `newest` the last changed follow.
pub fn search_words(
  database: pog.Connection,
  person person: String,
  where where: Where,
  query text: String,
  newest newest: Bool,
  limit limit: Int,
) -> Result(List(Record), Refusal) {
  search_store.store(database)
  |> search_handler.by_words(person, scoped(where), text:, newest:, limit:)
  |> answered(list.map(_, record))
}

fn scoped(where: Where) -> domain.Where {
  case where {
    Everywhere -> domain.Everywhere
    InTeam(name:) -> domain.InTeam(name)
    InAgent(name:) -> domain.InAgent(name)
  }
}

/// One pass: tells the engine what changed, and builds the index when there is
/// none. It takes as long as there is work. After an `Error` nothing is lost.
pub fn update_index(
  database: pog.Connection,
  engine: Engine,
) -> Result(IndexPass, Refusal) {
  update_handler.handle(index_store.store(database), engine)
  |> answered(fn(pass) {
    case pass {
      domain.Updated(refused:) -> Updated(refused:)
      domain.Busy -> Busy
      domain.NeedsRebuild -> NeedsRebuild
    }
  })
}

pub fn rebuild_index(
  database: pog.Connection,
  engine: Engine,
) -> Result(Option(Rebuilt), Refusal) {
  rebuild_handler.handle(index_store.store(database), engine)
  |> answered(
    option.map(_, fn(built) { Rebuilt(built.records, built.refused) }),
  )
}

pub fn clear_index(engine: Engine) -> Result(Nil, Refusal) {
  engine.clear()
  |> result.map_error(ports.engine_failed(engine, _))
  |> answered(fn(done) { done })
}

pub fn forget_index(database: pog.Connection) -> Result(Nil, Refusal) {
  index_store.forget(database) |> answered(fn(done) { done })
}

fn answered(
  result: Result(a, ports.StoreError),
  to: fn(a) -> b,
) -> Result(b, Refusal) {
  result
  |> result.map(to)
  |> result.map_error(fn(error) {
    case error {
      ports.Refused(domain.Invalid(field:)) -> Invalid(field:)
      ports.Refused(domain.NotFound) -> NotFound
      ports.Refused(domain.Denied) -> Denied
      ports.Refused(domain.IdReused) -> IdReused
      ports.Refused(domain.IndexNotReady) -> IndexNotReady
      ports.Refused(domain.Deleted) -> Deleted
      ports.StoreUnavailable(detail:) -> TryAgain(detail:)
      ports.StoreDefect(detail:) -> Failed(detail:)
    }
  })
}

fn outcome(step: domain.Step) -> Outcome {
  case step {
    domain.Applied -> Applied
    domain.Repeated -> Repeated
  }
}

fn record(record: domain.Record) -> Record {
  Record(
    record_id: record.record_id,
    owner: case record.owner {
      domain.Personal(person:) -> Personal(person)
      domain.Team(name:) -> Team(name)
    },
    origin: case record.origin {
      domain.Written(author:) -> Written(author)
      domain.Shared(author:, source_id:) -> Shared(author, source_id)
      domain.ByAgent(author:, turn_id:) -> ByAgent(author, turn_id)
    },
    agent: record.agent,
    text: record.text,
    created_at: record.created_at,
    updated_at: record.updated_at,
  )
}
