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
import gleam/crypto
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type Sandbox}
import hub/record
import hub/reply
import people.{type Person}
import rights
import sessions
import storage
import wisp.{type Response}

/// The sandboxes of the personal agent. Turns that compare reports use none.
pub fn sandbox(context: Context) -> Option(Sandbox) {
  case context.reports {
    [] -> context.sandbox
    _ -> None
  }
}

/// For a message: the conversation may be a new one.
pub fn open_conversation(
  context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  conversation(context, person.id, name) |> answer(context, person, next)
}

/// The session behind the conversation `name` of a person, a new one if they
/// had none.
pub fn conversation(
  context: Context,
  person_id: String,
  name: String,
) -> Result(String, rights.Refusal) {
  case is_local(person_id) {
    True -> local_id(context, name)
    False -> context.conversations.open(person_id, name, new_id())
  }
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
  |> answer(context, person, next)
}

/// `may_read_turn` when a stream opens: the decision is recorded once, not at
/// every page of it. An allowed one that cannot be recorded is not given.
pub fn may_open_stream(
  context: Context,
  person: Person,
  turn_id: String,
) -> Result(Bool, Nil) {
  use may <- result.try(may_read_turn(context, person, turn_id))
  let entry = fn(target, outcome) {
    record.action(audit.Person(person.id), None, "turn.read", target, outcome)
  }
  case may {
    True ->
      context.record(entry("turn/" <> turn_id, audit.Allowed))
      |> result.replace(True)
      |> result.map_error(not_recorded)
    False -> {
      // The id in the address may be any text, so it is not kept.
      record.keep(context, entry("turn", audit.Denied))
      Ok(False)
    }
  }
}

/// Their own turn, and they have not left. A plain answer, because the event
/// stream has a response type of its own. An `Error` says that nobody knows now.
pub fn may_read_turn(
  context: Context,
  person: Person,
  turn_id: String,
) -> Result(Bool, Nil) {
  case audit.events_after(context.journal, turn_id:, after: 0) {
    Ok(page) ->
      case session_of(page.events) {
        Ok(session_id) -> {
          use owner <- result.try(
            owner(context, session_id) |> result.map_error(log),
          )
          case owner == person.id {
            True -> is_active(context, owner)
            False -> Ok(False)
          }
        }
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

/// The person of a session, or nobody knows now.
pub fn owner_of(context: Context, session_id: String) -> Result(String, Nil) {
  owner(context, session_id) |> result.map_error(log)
}

/// Why no engine may work for the person of a session.
pub type Obstacle {
  NotActive
  /// Nobody knows now.
  Unknown
}

/// Asked at every step of a turn. The person may be gone since they asked. A
/// refusal is recorded here; a permission is recorded once, by `may_start_work`.
pub fn may_work(context: Context, session_id: String) -> Result(Nil, Obstacle) {
  work(context, session_id) |> result.replace(Nil)
}

/// `may_work` when a turn is claimed. A permission that cannot be recorded is
/// not given.
pub fn may_start_work(
  context: Context,
  session_id: String,
) -> Result(Nil, Obstacle) {
  use owner <- result.try(work(context, session_id))
  context.record(work_entry(owner, session_id, audit.Allowed))
  |> result.map_error(fn(failure) {
    not_recorded(failure)
    Unknown
  })
}

/// The owner of the session, when an engine may work for them.
fn work(context: Context, session_id: String) -> Result(String, Obstacle) {
  use owner <- result.try(
    owner(context, session_id)
    |> result.map_error(fn(refusal) {
      log(refusal)
      Unknown
    }),
  )
  case is_active(context, owner) {
    Ok(True) -> Ok(owner)
    Ok(False) -> {
      record.keep(context, work_entry(owner, session_id, audit.Denied))
      Error(NotActive)
    }
    Error(Nil) -> Error(Unknown)
  }
}

fn work_entry(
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

fn is_active(context: Context, person_id: String) -> Result(Bool, Nil) {
  use refusal <- result.map_error(context.is_active(person_id))
  case refusal {
    // A database that is away does not say that the person left.
    people.TryAgain(..) -> Nil
    _ -> wisp.log_error("people: " <> string.inspect(refusal))
  }
}

/// A key opens all files of a sandbox, so a turn gets one only for the sandbox
/// of the owner of its session. The stored name may be another one: an old hub
/// or an installation without sandboxes wrote the one of the local user.
pub fn is_own_sandbox(
  context: Context,
  sandbox: Sandbox,
  session_id: String,
  name: String,
) -> Result(Bool, Obstacle) {
  owner(context, session_id)
  |> result.map(fn(owner) { sandbox.name_of(owner) == name })
  |> result.map_error(fn(refusal) {
    log(refusal)
    Unknown
  })
}

/// The person who owns a session, and answers its questions.
pub fn owner(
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

/// Records what was decided about opening a conversation, the same entry for
/// the web and for Mattermost. A permission that could not be recorded is an
/// error and must not be given; a refusal stands either way.
pub fn record_conversation(
  context: Context,
  person_id: String,
  found: Result(String, rights.Refusal),
) -> Result(Nil, storage.Failure) {
  let entry = fn(target, outcome) {
    record.action(
      audit.Person(person_id),
      None,
      "conversation.access",
      target,
      outcome,
    )
  }
  case found {
    Ok(session_id) -> {
      let target = record.session_target(person_id, session_id)
      context.record(entry(target, audit.Allowed))
      |> result.map_error(fn(failure) {
        not_recorded(failure)
        failure
      })
    }
    // The name that was asked for is the text of the caller and is not kept.
    Error(rights.NotFound) | Error(rights.Invalid(_)) -> {
      record.keep(context, entry("conversation", audit.Denied))
      Ok(Nil)
    }
    Error(_) -> Ok(Nil)
  }
}

/// An allowed conversation is given only when the entry is written.
fn answer(
  found: Result(String, rights.Refusal),
  context: Context,
  person: Person,
  next: fn(String) -> Response,
) -> Response {
  let recorded = record_conversation(context, person.id, found)
  case found, recorded {
    Ok(session_id), Ok(Nil) -> next(session_id)
    Ok(_), Error(_) -> reply.problem("try_again", 503)
    Error(rights.NotFound), _ -> reply.refuse(sessions.UnknownSession)
    Error(rights.Invalid(_)), _ -> reply.refuse(sessions.InvalidSessionId)
    Error(rights.TryAgain), _ -> reply.problem("try_again", 503)
    Error(refusal), _ -> reply.defect("rights: " <> string.inspect(refusal))
  }
}

fn not_recorded(failure: storage.Failure) -> Nil {
  wisp.log_error("access not recorded: " <> string.inspect(failure))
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
