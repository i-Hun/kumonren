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
import hub/access_record
import hub/context.{type Context, type Sandbox}
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import rights.{type SessionRight}
import sessions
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

/// The session of a turn, if the person may read it now. A stream asks this when
/// it opens, and `may_read_session` for every page: the session of a turn never
/// changes. The decision is recorded here, not at every page. An allowed one
/// that cannot be recorded is not given.
pub fn may_open_stream(
  context: Context,
  person: Person,
  turn_id: String,
) -> Result(Option(String), Nil) {
  let entry = fn(target, outcome) {
    record.action(audit.Person(person.id), None, "turn.read", target, outcome)
  }
  use found <- result.try(session_of_turn(context, turn_id))
  use may <- result.try(case found {
    Some(session_id) -> may_read_session(context, person, session_id)
    None -> Ok(False)
  })
  case may {
    True ->
      context.record(entry("turn/" <> turn_id, audit.Allowed))
      |> result.replace(found)
      |> result.map_error(access_record.not_recorded)
    False -> {
      // The id in the address may be any text, so it is not kept.
      record.keep(context, entry("turn", audit.Denied))
      Ok(None)
    }
  }
}

/// Only a member of the team now. Anybody else, an administrator too, learns
/// nothing: not even whether the team exists.
pub fn require_member(
  context: Context,
  person: Person,
  team: String,
  next: fn() -> Response,
) -> Response {
  case context.conversations.may_use(person.id, "team/" <> team) {
    Ok(Nil) -> next()
    Error(refusal) ->
      case refusal {
        rights.NotFound | rights.Denied | rights.Invalid(_) -> {
          let _ =
            access_record.conversation(
              context,
              person.id,
              Error(rights.NotFound),
            )
          reply.refuse(sessions.UnknownSession)
        }
        rights.TeamExists
        | rights.RoleChanged
        | rights.LastAdministrator
        | rights.AdministratorExists
        | rights.TryAgain
        | rights.Failed(_) ->
          answer(Error(refusal), context, person, fn(_) { next() })
      }
  }
}

/// For a message to the agent of a team. The local user has a row too.
pub fn open_team_conversation(
  context: Context,
  person: Person,
  team: String,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  use <- require_member(context, person, team)
  context.conversations.open_team(person.id, team, name, new_id())
  |> answer(context, person, next)
}

pub fn require_team_conversation(
  context: Context,
  person: Person,
  team: String,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  use <- require_member(context, person, team)
  context.conversations.find_team(person.id, team, name)
  |> answer(context, person, next)
}

/// Their own session, they have not left and, for a team, are still a member. A
/// plain answer, because the event stream has a response type of its own. An
/// `Error` says that nobody knows now.
pub fn may_read_session(
  context: Context,
  person: Person,
  session_id: String,
) -> Result(Bool, Nil) {
  use right <- result.try(right_of(context, session_id))
  case right.person == person.id {
    True ->
      case may_go_on(context, right) {
        Ok(Nil) -> Ok(True)
        Error(NotActive) -> Ok(False)
        Error(Unknown) -> Error(Nil)
      }
    False -> Ok(False)
  }
}

fn session_of_turn(
  context: Context,
  turn_id: String,
) -> Result(Option(String), Nil) {
  case audit.first_event(context.journal, turn_id:) {
    // Every turn begins with the event that names its session.
    Ok(first) -> Ok(option.from_result(session_of(first)))
    Error(audit.UnknownTurn) | Error(audit.UnknownSequence) -> Ok(None)
    Error(audit.TryAgain) -> Error(Nil)
    Error(audit.Failed(detail:)) -> {
      wisp.log_error("audit: " <> detail)
      Error(Nil)
    }
  }
}

fn session_of(first: audit.Recorded) -> Result(String, Nil) {
  case dict.get(first.event.facts, "session_id") {
    Ok(audit.Code(session_id)) -> Ok(session_id)
    Ok(audit.Number(_)) | Error(Nil) -> Error(Nil)
  }
}

/// The person of a session, its team and what they may use, all from one
/// moment, or nobody knows now.
pub fn right_of(
  context: Context,
  session_id: String,
) -> Result(SessionRight, Nil) {
  context.conversations.right(session_id)
  |> result.map_error(person_answers.log_rights)
}

/// Why no engine may work for the person of a session.
pub type Obstacle {
  NotActive
  /// Nobody knows now.
  Unknown
}

/// Asked at every step of a turn. The person may be gone since they asked, or
/// may have left the team of the session. A refusal is recorded here; a
/// permission is recorded once, by `may_start_work`.
///
/// Two statements, one of `rights` and one of `people`: nothing of the answer is
/// kept for the next request.
pub fn may_work(
  context: Context,
  session_id: String,
) -> Result(SessionRight, Obstacle) {
  use right <- result.try(
    right_of(context, session_id) |> result.replace_error(Unknown),
  )
  case may_go_on(context, right) {
    Ok(Nil) -> Ok(right)
    Error(NotActive) -> {
      let entry = access_record.work(right.person, session_id, audit.Denied)
      record.keep(context, entry)
      Error(NotActive)
    }
    Error(Unknown) -> Error(Unknown)
  }
}

/// `may_work` when a turn is claimed. A permission that cannot be recorded is
/// not given.
pub fn may_start_work(
  context: Context,
  session_id: String,
) -> Result(SessionRight, Obstacle) {
  use right <- result.try(may_work(context, session_id))
  context.record(access_record.work(right.person, session_id, audit.Allowed))
  |> result.replace(right)
  |> result.map_error(fn(failure) {
    access_record.not_recorded(failure)
    Unknown
  })
}

fn may_go_on(context: Context, right: SessionRight) -> Result(Nil, Obstacle) {
  case is_active(context, right.person), right.team {
    Ok(True), None -> Ok(Nil)
    Ok(True), Some(team) ->
      case list.contains(right.scopes, team) {
        True -> Ok(Nil)
        False -> Error(NotActive)
      }
    Ok(False), _ -> Error(NotActive)
    Error(Nil), _ -> Error(Unknown)
  }
}

fn is_active(context: Context, person_id: String) -> Result(Bool, Nil) {
  use refusal <- result.map_error(context.is_active(person_id))
  person_answers.log_people(refusal)
}

/// A key opens all files of a sandbox, so a turn gets one only for the sandbox
/// of the owner of its session, and a turn of a team only for its own. The
/// stored name may be another one: an old hub wrote the one of the local user.
/// The empty name is no sandbox: a person's own agent works without one too, the
/// agent of a team does not.
pub fn is_own_sandbox(
  context: Context,
  right: SessionRight,
  turn_id: String,
  name: String,
) -> Bool {
  case right.team {
    Some(_) -> name == sessions.sandbox_operations.turn_name(turn_id)
    None -> {
      let own =
        option.map(context.sandbox, fn(all) { all.name_of(right.person) })
      name == "" || own == Some(name)
    }
  }
}

/// For what belongs to the person's own agent, as their board: a turn of a team
/// agent may neither read nor change it. `next` gets the owner.
pub fn require_own_agent(
  context: Context,
  session_id: String,
  refused: fn() -> Nil,
  next: fn(String) -> Response,
) -> Response {
  case right_of(context, session_id) {
    Ok(rights.SessionRight(team: Some(_), ..)) -> {
      refused()
      reply.problem("tool_denied", 403)
    }
    Ok(rights.SessionRight(person:, team: None, ..)) -> next(person)
    Error(Nil) -> reply.problem("try_again", 503)
  }
}

/// The person who owns a session, and answers its questions.
pub fn owner(
  context: Context,
  session_id: String,
) -> Result(String, rights.Refusal) {
  context.conversations.owner(session_id) |> person_answers.or_local
}

/// The local user names a session by its id, also one from before the people. An
/// id that belongs to somebody else, or to a team conversation, is absent.
fn local_id(context: Context, name: String) -> Result(String, rights.Refusal) {
  use right <- result.try(context.conversations.right(name))
  case is_local(right.person) && right.team == None {
    True -> Ok(name)
    False -> Error(rights.NotFound)
  }
}

/// An allowed conversation is given only when the entry is written.
fn answer(
  found: Result(String, rights.Refusal),
  context: Context,
  person: Person,
  next: fn(String) -> Response,
) -> Response {
  let recorded = access_record.conversation(context, person.id, found)
  case found, recorded {
    Ok(session_id), Ok(Nil) -> next(session_id)
    Ok(_), Error(_) -> reply.problem("try_again", 503)
    Error(refusal), _ -> person_answers.refused(refusal)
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
