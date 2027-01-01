//// What the action log keeps of the decisions of `hub/access`.

import audit
import gleam/bool
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/record
import read_log
import rights
import storage
import wisp

/// What was decided about opening a conversation, the same entry for the web and
/// for Mattermost. A page opens it again and again, so a permission is recorded
/// once an hour; one that could not be recorded is an error and must not be
/// given. A refusal stands either way.
pub fn conversation(
  context: Context,
  person_id: String,
  found: Result(String, rights.Refusal),
) -> Result(Nil, storage.Failure) {
  let entry = fn(target, outcome) {
    record.action(
      audit.Person(person_id),
      None,
      read_log.access,
      target,
      outcome,
    )
  }
  case found {
    Ok(session_id) -> {
      let target = record.session_target(person_id, session_id)
      {
        use known <- result.try(read_log.opened(
          context.database,
          person_id,
          target,
        ))
        use <- bool.guard(known, Ok(Nil))
        context.record(entry(target, audit.Allowed))
      }
      |> logged
    }
    // The name that was asked for is the text of the caller and is not kept.
    Error(rights.NotFound) | Error(rights.Invalid(_)) -> {
      record.keep(context, entry("conversation", audit.Denied))
      Ok(Nil)
    }
    Error(rights.Denied)
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists)
    | Error(rights.TryAgain)
    | Error(rights.Failed(_)) -> Ok(Nil)
  }
}

/// May an engine work for the owner of this session.
pub fn work(
  owner: String,
  session_id: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(
    audit.Engine,
    Some(owner),
    "engine.work",
    record.session_target(owner, session_id),
    outcome,
  )
}

/// The outcome of writing an entry, with a failure in the log.
pub fn logged(
  written: Result(a, storage.Failure),
) -> Result(a, storage.Failure) {
  use failure <- result.map_error(written)
  wisp.log_error("access not recorded: " <> string.inspect(failure))
  failure
}
