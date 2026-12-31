//// An administrator changes in the web UI what the hub takes from the company
//// directory. The change and what follows from it for the people of the
//// directory are one transaction.

import audit
import directory
import directory_settings.{type Settings}
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, Context}
import hub/directory_sync
import hub/sign_in_ways
import hub/stored_directory
import people.{type Person}
import pog
import rights
import storage

/// Why nothing was changed.
pub type Stop {
  Invalid(field: String)
  /// Somebody else changed the settings meanwhile.
  Changed
  /// The administrator would not be let in any more.
  ShutsYouOut
  TryAgain
  Failed(detail: String)
}

/// Without `settings` those of the environment hold again. `revision` is that of
/// the settings that were read, `None` for those of the environment.
pub fn save(
  context: Context,
  person: Person,
  settings: Option(Settings),
  revision: Option(Int),
  noted: audit.Action,
) -> Result(Nil, Stop) {
  use Nil <- result.try(case settings {
    None -> Ok(Nil)
    Some(settings) ->
      stored_directory.read(settings, "", [])
      |> result.replace(Nil)
      |> result.map_error(fn(wrong) { Invalid(wrong.field) })
  })
  use shut <- result.map({
    // A large directory takes longer than an ordinary change.
    use transaction <- storage.long_transaction(
      context.database,
      on_failure: failed,
    )
    use Nil <- result.try(
      directory.lock(directory.postgres(transaction))
      |> result.map_error(fn(refusal) { stopped(directory_sync.Copy(refusal)) }),
    )
    use Nil <- result.try(write(transaction, settings, revision))
    use Nil <- result.try(
      audit.record_action(transaction, noted) |> result.map_error(failed),
    )
    let context = Context(..context, database: transaction)
    use now <- result.try(
      sign_in_ways.directory(context) |> result.map_error(failed),
    )
    use shut <- result.try(case now {
      None -> Ok([])
      Some(scim) ->
        directory_sync.follow_all(transaction, scim, person)
        |> result.map_error(stopped)
    })
    use active <- result.try(
      people.is_active(people.in_transaction(transaction), person.id)
      |> result.map_error(fn(refusal) {
        stopped(directory_sync.People(refusal))
      }),
    )
    use <- bool.guard(!active, Error(ShutsYouOut))
    Ok(shut)
  })
  list.each(shut, directory_sync.forget_keys(context.database, _))
}

fn write(
  transaction: pog.Connection,
  settings: Option(Settings),
  revision: Option(Int),
) -> Result(Nil, Stop) {
  use written <- result.try(
    case settings, revision {
      Some(settings), _ ->
        directory_settings.save(transaction, settings)
        |> result.map(option.is_some)
      None, Some(revision) -> directory_settings.drop(transaction, revision)
      None, None -> Ok(True)
    }
    |> result.map_error(failed),
  )
  case written {
    True -> Ok(Nil)
    False -> Error(Changed)
  }
}

fn stopped(stop: directory_sync.Stop) -> Stop {
  let again = case stop {
    directory_sync.Copy(refusal) -> refusal == directory.TryAgain
    directory_sync.Rights(refusal) -> refusal == rights.TryAgain
    directory_sync.Database(failure) -> failure == storage.Unavailable
    directory_sync.Keys(_) -> False
    directory_sync.People(refusal) ->
      case refusal {
        people.TryAgain(_) -> True
        people.NotSignedIn
        | people.AttemptRefused
        | people.ProviderRefused(_)
        | people.PersonDisabled
        | people.AwaitingApproval
        | people.UnknownPerson
        | people.LocalUser
        | people.Failed(_) -> False
      }
  }
  case again {
    True -> TryAgain
    False -> Failed(string.inspect(stop))
  }
}

fn failed(failure: storage.Failure) -> Stop {
  case failure {
    storage.Unavailable -> TryAgain
    storage.Constraint(_) | storage.Defect(_) -> Failed(string.inspect(failure))
  }
}
