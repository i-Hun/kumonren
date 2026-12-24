//// Public entry of the memory module. Other packages import only this file.
////
//// A record belongs to one person or to one team. A person writes records of
//// their own, and only `share` copies one into a team. The copy lives on its
//// own: what happens to the original does not change it.
////
//// | | owner | member who shared it | lead or administrator who is a member | other member |
//// |---|---|---|---|---|
//// | read a personal record, correct, delete, share | yes | | no | no |
//// | read a team record | | yes | yes | yes |
//// | correct, delete a team record | | yes | yes | no |
////
//// Access is read at every call. What a person may not see is `NotFound`, like
//// an id that does not exist. The caller has checked that they are signed in;
//// a person who was shut out is refused here too.
////
//// A team is named without `team/`. The types are repeated in `memory/domain`,
//// because the slices cannot import this file.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import memory/adapters
import memory/add_record/handler as add_handler
import memory/correct_record/handler as correct_handler
import memory/delete_record/handler as delete_handler
import memory/domain
import memory/list_records/handler as list_handler
import memory/list_team_records/handler as list_team_handler
import memory/ports
import memory/share_record/handler as share_handler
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
}

/// One record with its whole text.
pub type Record {
  Record(
    record_id: String,
    owner: Owner,
    origin: Origin,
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
  /// The person sees the team record, but did not share it and does not manage
  /// the team.
  Denied
  /// The id belongs to other content.
  IdReused
  TryAgain
  Failed(detail: String)
}

/// Its functions are for this module; other packages only pass it on.
pub type Store =
  ports.Store

/// The records in the database of the hub. Access is read from the tables of
/// people and rights there.
pub fn postgres(db: pog.Connection) -> Store {
  adapters.postgres(db)
}

/// `record_id` is the request key: the same text again is `Repeated`, other
/// content is `IdReused`.
pub fn add(
  store: Store,
  person person: String,
  record_id record_id: String,
  text text: String,
) -> Result(Outcome, Refusal) {
  add_handler.handle(store, person:, record_id:, text:) |> answered(outcome)
}

/// Every record of the person, oldest first. This is also their export.
pub fn records(
  store: Store,
  person person: String,
) -> Result(List(Record), Refusal) {
  list_handler.handle(store, person) |> answered(list.map(_, record))
}

/// The records of a team, oldest first, for a current member.
pub fn team_records(
  store: Store,
  person person: String,
  team team: String,
) -> Result(List(Record), Refusal) {
  list_team_handler.handle(store, person:, team:)
  |> answered(list.map(_, record))
}

/// `team` is `None` for a record of their own.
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

/// Copies an own record into a team of the person. `copy_id` is the id of a new
/// copy; a team that has one already answers with its id and `Repeated`.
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
      ports.StoreUnavailable -> TryAgain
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
    },
    text: record.text,
    created_at: record.created_at,
    updated_at: record.updated_at,
  )
}
