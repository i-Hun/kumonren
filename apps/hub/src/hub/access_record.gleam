//// What the action log keeps of the decisions of `hub/access`.

import audit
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
/// for Mattermost. A permission that could not be recorded is an error and must
/// not be given; a refusal stands either way.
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
      context.record(entry(target, audit.Allowed))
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

/// The same for an answer that only shows the conversation. A page asks for it
/// again and again, so a permission is not recorded when one was within the hour.
pub fn reading(
  context: Context,
  person_id: String,
  found: Result(String, rights.Refusal),
) -> Result(Nil, storage.Failure) {
  let known = {
    use session_id <- result.try(result.replace_error(found, Nil))
    record.session_target(person_id, session_id)
    |> read_log.opened(context.database, person_id, _)
    |> logged
    |> result.replace_error(Nil)
  }
  case known {
    Ok(True) -> Ok(Nil)
    // When nobody knows, one entry too many is better than none.
    Ok(False) | Error(Nil) -> conversation(context, person_id, found)
  }
}

/// A page opens the events of a turn again after every break and reload, so a
/// permission is not recorded when one was within the hour.
pub fn stream(
  context: Context,
  person_id: String,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  let target = "turn/" <> turn_id
  case read_log.streamed(context.database, person_id, target) |> logged {
    Ok(True) -> Ok(Nil)
    // When nobody knows, one entry too many is better than none.
    Ok(False) | Error(_) ->
      context.record(turn_read(person_id, target, audit.Allowed))
      |> logged
  }
}

pub fn turn_read(
  person_id: String,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(audit.Person(person_id), None, read_log.stream, target, outcome)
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
