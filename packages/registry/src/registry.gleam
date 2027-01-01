//// Public entry of the registry. Other packages import only this file.
////
//// One place for skills, MCP servers and agent profiles: a published version
//// never changes, a label says which version is in use, and a rollback moves
//// the label back.
////
//// `scopes` are the scopes in which the person may take this step: the caller
//// takes them from the rights of the person, this module knows no users. A
//// record of any other scope gives `NotFound`, exactly like a record that does
//// not exist.
////
//// Every write adds an entry to the action log of `audit` in its transaction:
//// `registry.draft_saved`, `registry.submitted`, `registry.published`,
//// `registry.rejected` or `registry.label_moved`, with the scope as target.
//// A repeat or a refused call changes nothing and adds nothing.
////
//// The types are repeated in `registry/domain`, because the slices need them
//// and cannot import this file.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import registry/change_state/handler as change_state_handler
import registry/change_state/postgres as change_state_postgres
import registry/domain
import registry/erase/sql as erase_sql
import registry/list_labelled/handler as list_labelled_handler
import registry/list_newest/handler as list_newest_handler
import registry/move_label/handler as move_label_handler
import registry/postgres as registry_postgres
import registry/read_history/handler as read_history_handler
import registry/read_history/postgres as history_postgres
import registry/read_labelled_many/handler as read_labelled_many_handler
import registry/read_version/handler as read_version_handler
import registry/save_draft/handler as save_draft_handler
import registry/skill_scopes/sql as scope_sql
import registry/store as registry_store
import registry/store_error
import registry/version_snapshot/sql as snapshot_sql
import storage

/// What the text describes. This module never reads it.
pub type Kind {
  Skill
  McpServer
  AgentProfile
}

/// The key of a record. `scope` is its owner.
pub type Record {
  Record(scope: String, kind: Kind, name: String)
}

/// `Published` and `Rejected` are final.
pub type State {
  Draft
  InReview
  Published
  Rejected
}

/// How a version moves on: into review, or out of it.
pub type Step {
  Submit
  Publish
  Reject
}

/// One text of a record, without the text itself. `number` counts from 1.
pub type Version {
  Version(
    number: Int,
    state: State,
    sha256: String,
    /// Who saved the text.
    author: String,
    /// Who made the last step.
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// One move of a label. `number` counts the moves of this label from 1.
pub type Move {
  Move(
    label: String,
    number: Int,
    version: Int,
    moved_by: String,
    moved_at: Timestamp,
  )
}

/// Versions by number, and moves by label and number. A label points where its
/// last move says.
pub type History {
  History(versions: List(Version), moves: List(Move))
}

/// Which version of a record to read.
pub type Selector {
  /// A version in any state.
  Numbered(Int)
  /// The version under a label, always a published one.
  Labelled(String)
}

/// A step that was written now, or was already written.
pub type Outcome {
  Done
  Repeated
}

/// Why nothing was done. After `TryAgain` the outcome may be unknown.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  /// There is no such record, version or label, or it is not in `scopes`.
  NotFound
  /// The record has a draft already.
  DraftExists(version: Int)
  /// Another version is in review.
  ReviewBusy(version: Int)
  /// The next version of this record has another number.
  VersionNotNext(next: Int)
  /// The version is in a state that does not allow the step.
  WrongState(state: State)
  /// The text is not the one that the caller saw.
  TextChanged
  /// Somebody moved the label after the caller saw it.
  LabelMoved
  TryAgain
  Failed(detail: String)
}

/// A registry store. Other packages only pass it on.
pub type Store =
  registry_store.Store

/// Every write is a transaction of its own.
pub fn postgres(database: pog.Connection) -> Store {
  registry_store.OwnTransaction(database)
}

/// The same store inside the open transaction of the caller, so that a change
/// of a record and the change it belongs to are stored or rolled back together.
/// After an `Error` the caller must roll back. The record stays locked until
/// the transaction ends.
pub fn in_transaction(transaction: pog.Connection) -> Store {
  registry_store.CallerTransaction(transaction)
}

/// Starts the next version, the first one creates the record; or changes the
/// draft. A record has one draft at a time.
///
/// `version` is the last number plus one for a new version, so a repeat starts
/// nothing twice. `seen` is `None` for a new version and the digest of the
/// draft that the person changed otherwise.
pub fn save_draft(
  store: Store,
  scopes scopes: List(String),
  record record: Record,
  version version: Int,
  body body: String,
  seen seen: Option(String),
  person person: String,
) -> Result(Outcome, Refusal) {
  save_draft_handler.handle(
    store,
    save_draft_handler.Command(
      scopes:,
      scope: record.scope,
      kind: kind_to_domain(record.kind),
      name: record.name,
      version:,
      body:,
      seen:,
      person:,
    ),
  )
  |> answer(outcome)
}

/// Sends a draft to review, publishes it or rejects it. One version is in
/// review at a time; published and rejected are final. `sha256` names the text
/// that the person or the check saw, so nothing else can be published.
///
/// Whether this person may publish, also their own text, is a right checked by the caller.
pub fn change_state(
  store: Store,
  scopes scopes: List(String),
  record record: Record,
  version version: Int,
  sha256 sha256: String,
  step step: Step,
  person person: String,
) -> Result(Outcome, Refusal) {
  change_state_handler.handle(
    store,
    change_state_handler.Command(
      scopes:,
      scope: record.scope,
      kind: kind_to_domain(record.kind),
      name: record.name,
      version:,
      sha256:,
      step: step_to_domain(step),
      person:,
    ),
  )
  |> answer(outcome)
}

/// Archives an untouched, imported skill draft without submitting it for review.
/// The caller must verify import ownership and save the replacement in this
/// transaction. A published or reviewed version cannot be superseded this way.
pub fn supersede_skill_draft(
  transaction: pog.Connection,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
  version version: Int,
  sha256 sha256: String,
  person person: String,
) -> Result(Nil, Refusal) {
  let changed = {
    use target <- result.try(allowed_target(scopes, Record(scope, Skill, name)))
    change_state_postgres.supersede(
      transaction,
      target,
      version,
      sha256,
      person,
    )
  }
  answer(changed, fn(value) { value })
}

/// Points a label at a published version. `seen` is the number of the last
/// move that the person saw in the history, 0 for a new label: of two people
/// who saw the same place, the second gets `LabelMoved` and looks again.
pub fn move_label(
  store: Store,
  scopes scopes: List(String),
  record record: Record,
  label label: String,
  version version: Int,
  seen seen: Int,
  person person: String,
) -> Result(Outcome, Refusal) {
  move_label_handler.handle(
    store,
    move_label_handler.Command(
      scopes:,
      scope: record.scope,
      kind: kind_to_domain(record.kind),
      name: record.name,
      label:,
      version:,
      seen:,
      person:,
    ),
  )
  |> answer(outcome)
}

/// One version with its text. Whoever puts a version to use takes it by a
/// label: a number also gives drafts and rejected versions.
pub fn read_version(
  store: Store,
  scopes scopes: List(String),
  record record: Record,
  selector selector: Selector,
) -> Result(#(Version, String), Refusal) {
  read_version_handler.handle(
    registry_store.connection(store),
    read_version_handler.Command(
      scopes:,
      scope: record.scope,
      kind: kind_to_domain(record.kind),
      name: record.name,
      selector: case selector {
        Numbered(number) -> domain.Numbered(number)
        Labelled(label) -> domain.Labelled(label)
      },
    ),
  )
  |> answer(fn(found) { #(version(found.0), found.1) })
}

/// The version under a label of every record of one kind that the caller may
/// use, without the texts: all records of `scopes` and the single records in
/// `singles`. Records without this label are not in the list.
///
/// Whoever shares a record with another scope answers for `singles`: this
/// module does not check them.
pub fn list_labelled(
  store: Store,
  scopes scopes: List(String),
  kind kind: Kind,
  singles singles: List(#(String, String)),
  label label: String,
) -> Result(List(#(Record, Version)), Refusal) {
  list_labelled_handler.handle(
    registry_store.connection(store),
    list_labelled_handler.Command(
      scopes:,
      kind: kind_to_domain(kind),
      singles:,
      label:,
    ),
  )
  |> answer(list.map(_, listed(_, kind)))
}

/// `read_version` under a label for many records of one kind in one query. A
/// record that it would not find is not in the list.
pub fn read_labelled_many(
  store: Store,
  scopes scopes: List(String),
  kind kind: Kind,
  records records: List(#(String, String)),
  label label: String,
) -> Result(List(#(Record, Version, String)), Refusal) {
  read_labelled_many_handler.handle(
    registry_store.connection(store),
    read_labelled_many_handler.Command(
      scopes:,
      kind: kind_to_domain(kind),
      records:,
      label:,
    ),
  )
  |> answer(
    list.map(_, fn(found) {
      let #(record, version) = listed(found.0, kind)
      #(record, version, found.1)
    }),
  )
}

/// The newest version of every record of one kind in `scopes`, in any state and
/// without its text: for those who write there, because a draft has no label.
pub fn list_newest(
  store: Store,
  scopes scopes: List(String),
  kind kind: Kind,
) -> Result(List(#(Record, Version)), Refusal) {
  list_newest_handler.handle(
    registry_store.connection(store),
    scopes,
    kind_to_domain(kind),
  )
  |> answer(list.map(_, listed(_, kind)))
}

/// Every version and every move, for those who write there: it shows drafts and
/// rejected versions.
pub fn read_history(
  store: Store,
  scopes scopes: List(String),
  record record: Record,
) -> Result(History, Refusal) {
  read_history_handler.handle(
    registry_store.connection(store),
    read_history_handler.Command(
      scopes:,
      scope: record.scope,
      kind: kind_to_domain(record.kind),
      name: record.name,
    ),
  )
  |> answer(history)
}

/// Identifies this lifetime of a record, even if its key is reused after
/// erasure. Give the connection of the caller's transaction when identifying
/// a record for a write in that transaction.
pub fn resource_id(
  database: pog.Connection,
  scopes scopes: List(String),
  record record: Record,
) -> Result(Int, Refusal) {
  let found = {
    use target <- result.try(allowed_target(scopes, record))
    registry_postgres.resource_id(database, target)
  }
  answer(found, fn(id) { id })
}

/// Keep this record's versions and label stable without waiting for a writer.
pub fn try_hold_record(
  transaction: pog.Connection,
  record: Record,
) -> Result(Bool, storage.Failure) {
  registry_postgres.try_hold_record(
    transaction,
    record.scope,
    kind_to_domain(record.kind),
    record.name,
  )
}

/// Reads history with the same record lock used for versions and label moves.
/// The caller must keep the transaction open until its dependent write ends.
pub fn locked_history(
  transaction: pog.Connection,
  scopes scopes: List(String),
  record record: Record,
) -> Result(History, Refusal) {
  let locked = {
    use target <- result.try(allowed_target(scopes, record))
    history_postgres.locked(transaction, target)
  }
  answer(locked, history)
}

fn allowed_target(
  scopes: List(String),
  record: Record,
) -> Result(domain.Target, store_error.StoreError) {
  domain.target(
    scopes:,
    scope: record.scope,
    kind: kind_to_domain(record.kind),
    name: record.name,
  )
  |> result.map_error(store_error.Refused)
}

fn history(history: domain.History) -> History {
  History(
    versions: list.map(history.versions, version),
    moves: list.map(history.moves, fn(move) {
      let domain.Move(label:, number:, version:, moved_by:, moved_at:) = move
      Move(label:, number:, version:, moved_by:, moved_at:)
    }),
  )
}

fn listed(listed: domain.Listed, kind: Kind) -> #(Record, Version) {
  let domain.Listed(scope:, name:, version: found) = listed
  #(Record(scope:, kind:, name:), version(found))
}

fn kind_to_domain(kind: Kind) -> domain.Kind {
  case kind {
    Skill -> domain.Skill
    McpServer -> domain.McpServer
    AgentProfile -> domain.AgentProfile
  }
}

fn step_to_domain(step: Step) -> domain.Step {
  case step {
    Submit -> domain.Submit
    Publish -> domain.Publish
    Reject -> domain.Reject
  }
}

fn state(state: domain.State) -> State {
  case state {
    domain.Draft -> Draft
    domain.InReview -> InReview
    domain.Published -> Published
    domain.Rejected -> Rejected
  }
}

fn version(version: domain.Version) -> Version {
  let domain.Version(
    number:,
    state: from,
    sha256:,
    author:,
    changed_by:,
    changed_at:,
  ) = version
  Version(
    number:,
    state: state(from),
    sha256:,
    author:,
    changed_by:,
    changed_at:,
  )
}

fn outcome(outcome: domain.Outcome) -> Outcome {
  case outcome {
    domain.Done -> Done
    domain.Repeated -> Repeated
  }
}

fn answer(
  result: Result(a, store_error.StoreError),
  convert: fn(a) -> b,
) -> Result(b, Refusal) {
  case result {
    Ok(value) -> Ok(convert(value))
    Error(store_error.Refused(refusal)) -> Error(refused(refusal))
    Error(store_error.StoreUnavailable) -> Error(TryAgain)
    Error(store_error.StoreDefect(detail:)) -> Error(Failed(detail:))
  }
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.Invalid(field:) -> Invalid(field:)
    domain.NotFound -> NotFound
    domain.DraftExists(version:) -> DraftExists(version:)
    domain.ReviewBusy(version:) -> ReviewBusy(version:)
    domain.VersionNotNext(next:) -> VersionNotNext(next:)
    domain.WrongState(state: from) -> WrongState(state: state(from))
    domain.TextChanged -> TextChanged
    domain.LabelMoved -> LabelMoved
  }
}

/// Deletes everything in one scope with its history and returns the
/// digests of the texts that were in it.
pub fn erase_scope(
  transaction: pog.Connection,
  scope scope: String,
) -> Result(List(String), storage.Failure) {
  erase_sql.erase_scope(transaction, scope)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.sha256 }) })
  |> result.map_error(storage.failure)
}

/// Those of these digests whose text no version has.
pub fn unused_digests(
  database: pog.Connection,
  digests: List(String),
) -> Result(List(String), storage.Failure) {
  erase_sql.unused_digests(database, digests)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.digest }) })
  |> result.map_error(storage.failure)
}

/// Every scope that has a skill, for work that goes through all of them.
pub fn skill_scopes(
  database: pog.Connection,
) -> Result(List(String), storage.Failure) {
  scope_sql.list_skill_scopes(database)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.scope }) })
  |> result.map_error(storage.failure)
}

/// In the caller's transaction, keep registry versions and normal label moves
/// stable until the decision commits. If a writer is active, fail without waiting.
pub fn lock_version_writes(
  transaction: pog.Connection,
) -> Result(Nil, storage.Failure) {
  snapshot_sql.lock_resources(transaction)
  |> result.try(fn(_) { snapshot_sql.lock_resource_versions(transaction) })
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// The distinct bodies of published skill versions matching the checked
/// digests, regardless of their current labels.
pub fn published_skill_bodies(
  database: pog.Connection,
  checked_digests: List(String),
) -> Result(List(String), storage.Failure) {
  case checked_digests {
    [] -> Ok([])
    [_, ..] ->
      snapshot_sql.published_skill_bodies(database, checked_digests)
      |> result.map(fn(found) { list.map(found.rows, fn(row) { row.body }) })
      |> result.map_error(storage.failure)
  }
}
