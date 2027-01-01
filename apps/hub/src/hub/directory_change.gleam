//// An administrator changes in the web UI what the hub takes from the company
//// directory. The change and what follows from it for this administrator are one
//// transaction. The other people follow in steps.

import audit
import directory
import directory_settings.{type Settings}
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Scim}
import hub/context.{type Context, Context}
import hub/directory_settle
import hub/directory_sync
import hub/directory_word
import hub/sign_in_ways
import hub/stored_directory
import people.{type Person}
import pog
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
    use transaction <- storage.transaction(context.database, on_failure: failed)
    use Nil <- result.try(
      directory.lock(directory.postgres(transaction))
      |> result.map_error(fn(refusal) { stopped(directory_sync.Copy(refusal)) }),
    )
    use Nil <- result.try(write(transaction, settings, revision))
    use Nil <- result.try(
      audit.record_action(transaction, noted) |> result.map_error(failed),
    )
    use Nil <- result.try(
      directory_settle.promise(transaction, directory_settle.Everybody)
      |> result.map_error(failed),
    )
    use now <- result.try(
      sign_in_ways.directory(Context(..context, database: transaction))
      |> result.map_error(failed),
    )
    use shut <- result.try(case now {
      Some(scim) if scim.issuer == person.issuer ->
        follow_own(transaction, scim, person.subject)
        |> result.map_error(stopped)
      Some(_) | None -> Ok([])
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
  directory_settle.begin(context, directory_settle.Everybody)
}

/// What is to follow for the one who saves, before the answer to them. Without a
/// list of groups a word of the provider changes nothing for somebody whom the
/// directory holds, but a change of the settings does.
fn follow_own(
  transaction: pog.Connection,
  scim: Scim,
  subject: String,
) -> Result(List(String), directory_sync.Stop) {
  use own <- result.try(
    directory.signing_in(directory.postgres(transaction), subject:)
    |> result.map_error(directory_sync.Copy),
  )
  case own {
    Some(user) ->
      directory_sync.follow(transaction, scim, [user], released: None)
    None -> directory_word.recheck(transaction, scim, subject)
  }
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
  case directory_sync.is_temporary(stop) {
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
