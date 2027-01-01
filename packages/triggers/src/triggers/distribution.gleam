//// A distribution can install or revise prompt-only personal cron triggers.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers/calendar/postgres as clock
import triggers/create/handler as creating
import triggers/create/postgres as create
import triggers/domain
import triggers/ids
import triggers/manage/postgres as manage
import triggers/manage/sql

pub type Refusal {
  Invalid(domain.Invalid)
  TooMany
  NameTaken
  NoLongerManaged
  NotStored(storage.Failure)
}

/// Check a proposed schedule without writes or locks, for a read-only preview.
pub fn check(
  database: pog.Connection,
  person: String,
  name: String,
  prompt: String,
  expression: String,
  zone: String,
  previous: Option(String),
  now: Int,
) -> Result(Nil, Refusal) {
  use #(draft, _) <- result.try(planned(
    database,
    name,
    prompt,
    expression,
    zone,
    now,
  ))
  available(database, person, draft.name, previous)
}

/// Check one quota snapshot for all additions. Apply holds the same lock as
/// ordinary schedule creation until the outer transaction finishes.
pub fn capacity(
  database: pog.Connection,
  person: String,
  additions: Int,
  applying: Bool,
) -> Result(Nil, Refusal) {
  use <- bool.guard(additions == 0, Ok(Nil))
  use Nil <- result.try(case applying {
    True -> create.lock_person(database, person) |> result.map_error(NotStored)
    False -> Ok(Nil)
  })
  use count <- result.try(
    create.count(database, person, None) |> result.map_error(NotStored),
  )
  case count + additions <= domain.per_person {
    True -> Ok(Nil)
    False -> Error(TooMany)
  }
}

/// Whether an installed schedule has been removed since. On apply the row of a
/// present one stays locked, so a removal waits until the update commits.
pub fn removed(
  database: pog.Connection,
  person: String,
  name: String,
  id: String,
  applying: Bool,
) -> Result(Bool, Refusal) {
  let present = case applying {
    True ->
      sql.resume_plan(database, id, person)
      |> result.map(fn(found) { found.rows != [] })
      |> result.map_error(storage.failure)
    False ->
      manage.distribution_target(database, person, name, Some(id))
      |> result.map(fn(status) { status.0 })
  }
  present
  |> result.map(bool.negate)
  |> result.map_error(NotStored)
}

/// Stage a schedule paused. `previous` comes from the caller's installation
/// record, never from a name lookup. Joins the caller's transaction if open.
pub fn stage(
  database: pog.Connection,
  person: String,
  name: String,
  prompt: String,
  expression: String,
  zone: String,
  previous: Option(String),
  now: Int,
) -> Result(String, Refusal) {
  use tx <- storage.transaction(database, NotStored)
  use Nil <- result.try(
    create.lock_person(tx, person) |> result.map_error(NotStored),
  )
  use #(draft, start) <- result.try(planned(
    tx,
    name,
    prompt,
    expression,
    zone,
    now,
  ))
  use Nil <- result.try(available(tx, person, draft.name, previous))
  use count <- result.try(
    create.count(tx, person, previous) |> result.map_error(NotStored),
  )
  use <- bool.guard(count >= domain.per_person, Error(TooMany))
  case previous {
    None -> {
      let id = ids.new()
      use added <- result.try(
        create.add(tx, id, person, draft, start, managed: True)
        |> result.map_error(NotStored),
      )
      case added {
        True -> Ok(id)
        False ->
          Error(
            NotStored(storage.Defect("distribution schedule id already used")),
          )
      }
    }
    Some(id) -> {
      use revised <- result.try(
        manage.revise_cron(
          tx,
          person,
          id,
          draft.name,
          draft.prompt,
          expression,
          zone,
          start,
        )
        |> result.map_error(NotStored),
      )
      case revised {
        True -> Ok(id)
        False -> Error(NoLongerManaged)
      }
    }
  }
}

fn planned(
  database: pog.Connection,
  name: String,
  prompt: String,
  expression: String,
  zone: String,
  now: Int,
) -> Result(#(domain.Draft, Option(domain.Start)), Refusal) {
  let draft =
    domain.Draft(
      None,
      name,
      prompt,
      None,
      domain.Cron(expression, zone),
      None,
      domain.Kept,
      None,
    )
  creating.planned(clock.calendar(database), draft, now:)
  |> result.map_error(fn(refusal) {
    case refusal {
      creating.Invalid(invalid) -> Invalid(invalid)
      creating.TooMany -> TooMany
      creating.NotStored(failure) -> NotStored(failure)
    }
  })
}

fn available(
  database: pog.Connection,
  person: String,
  name: String,
  previous: Option(String),
) -> Result(Nil, Refusal) {
  use #(owned, taken) <- result.try(
    manage.distribution_target(database, person, name, previous)
    |> result.map_error(NotStored),
  )
  use <- bool.guard(option.is_some(previous) && !owned, Error(NoLongerManaged))
  case taken {
    True -> Error(NameTaken)
    False -> Ok(Nil)
  }
}

pub fn message(refusal: Refusal) -> String {
  case refusal {
    Invalid(invalid) -> "Invalid schedule: " <> domain.invalid_code(invalid)
    TooMany -> "The personal schedule limit has been reached."
    NameTaken -> "An unmanaged schedule already uses this name."
    NoLongerManaged ->
      "The previously installed schedule is no longer available."
    NotStored(_) -> "The schedule could not be checked or saved."
  }
}
