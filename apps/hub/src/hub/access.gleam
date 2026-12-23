//// May a person use a conversation or a turn. The one place that answers it, for
//// the pages, the API, the event stream and the engine that works for the
//// person. Something that a person may not use looks to them as if it did not
//// exist.
////
//// A person knows a conversation by its name in the address. Everything after
//// the check uses the id that the check gives.
////
//// A session without an owner in `rights` belongs to the local user: it is older
//// than the people of a company, or the local user started it.

import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import hub/context.{type Context, type Sandbox}
import hub/reply
import people.{type Person}
import rights
import sessions
import wisp.{type Response}

/// The sandbox of the personal agent. Turns that compare reports use none.
pub fn sandbox(context: Context) -> Option(Sandbox) {
  case context.reports {
    [] -> context.sandbox
    _ -> None
  }
}

/// May the person start a conversation at all. There is one sandbox with one
/// disk, and it belongs to the local user: a second person in it could read the
/// files of the first.
pub fn may_start(context: Context, person_id: String) -> Bool {
  is_local(person_id) || sandbox(context) == None
}

/// For a message: the conversation may be a new one.
pub fn open_conversation(
  context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  use <- bool.lazy_guard(!may_start(context, person.id), fn() {
    reply.problem("no_own_sandbox", 403)
  })
  case is_local(person.id) {
    True -> local_id(context, name)
    False -> context.conversations.open(person.id, name, new_id())
  }
  |> answer(next)
}

/// For everything else: the conversation is there already.
pub fn require_conversation(
  context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  case is_local(person.id) {
    True -> local_id(context, name)
    False -> context.conversations.find(person.id, name)
  }
  |> answer(next)
}

/// A plain answer, because the event stream has a response type of its own. An
/// `Error` says that nobody knows now.
pub fn may_read_turn(
  context: Context,
  person: Person,
  turn_id: String,
) -> Result(Bool, Nil) {
  case audit.events_after(context.journal, turn_id:, after: 0) {
    Ok(page) ->
      case session_of(page.events) {
        Ok(session_id) ->
          owner(context, session_id)
          |> result.map(fn(owner) { owner == person.id })
          |> result.map_error(log)
        // Every turn begins with the event that names its session.
        Error(Nil) -> Ok(False)
      }
    Error(audit.UnknownTurn) | Error(audit.UnknownSequence) -> Ok(False)
    Error(audit.TryAgain) -> Error(Nil)
    Error(audit.Failed(detail:)) -> {
      wisp.log_error("audit: " <> detail)
      Error(Nil)
    }
  }
}

fn session_of(events: List(audit.Recorded)) -> Result(String, Nil) {
  use first <- result.try(list.first(events))
  case dict.get(first.event.facts, "session_id") {
    Ok(audit.Code(session_id)) -> Ok(session_id)
    _ -> Error(Nil)
  }
}

/// Why no engine may work for the person of a session.
pub type Obstacle {
  NotActive
  NoOwnSandbox
  /// Nobody knows now.
  Unknown
}

/// Asked before a turn starts and at every step of it. The person may be gone
/// since they asked, and the installation may have got a sandbox.
pub fn may_work(context: Context, session_id: String) -> Result(Nil, Obstacle) {
  use owner <- result.try(
    owner(context, session_id)
    |> result.map_error(fn(refusal) {
      log(refusal)
      Unknown
    }),
  )
  use <- bool.guard(!may_start(context, owner), Error(NoOwnSandbox))
  case context.is_active(owner) {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(NotActive)
    // A database that is away does not say that the person left.
    Error(people.TryAgain(..)) -> Error(Unknown)
    Error(refusal) -> {
      wisp.log_error("people: " <> string.inspect(refusal))
      Error(Unknown)
    }
  }
}

fn owner(
  context: Context,
  session_id: String,
) -> Result(String, rights.Refusal) {
  case context.conversations.owner(session_id) {
    Error(rights.NotFound) -> Ok(people.local_user.id)
    other -> other
  }
}

/// The local user names a session by its id, also one from before the people. An
/// id that belongs to somebody else is absent.
fn local_id(context: Context, name: String) -> Result(String, rights.Refusal) {
  use owner <- result.try(owner(context, name))
  case is_local(owner) {
    True -> Ok(name)
    False -> Error(rights.NotFound)
  }
}

fn answer(
  found: Result(String, rights.Refusal),
  next: fn(String) -> Response,
) -> Response {
  case found {
    Ok(session_id) -> next(session_id)
    Error(rights.NotFound) -> reply.refuse(sessions.UnknownSession)
    Error(rights.Invalid(_)) -> reply.refuse(sessions.InvalidSessionId)
    Error(rights.TryAgain) -> reply.problem("try_again", 503)
    Error(refusal) -> reply.defect("rights: " <> string.inspect(refusal))
  }
}

fn log(refusal: rights.Refusal) -> Nil {
  case refusal {
    rights.TryAgain -> Nil
    _ -> wisp.log_error("rights: " <> string.inspect(refusal))
  }
}

fn is_local(person_id: String) -> Bool {
  person_id == people.local_user.id
}

fn new_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
