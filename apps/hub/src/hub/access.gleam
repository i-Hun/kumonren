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
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access_record
import hub/context.{type Context, type Sandbox}
import hub/key_session
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import rights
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
      |> result.map_error(access_record.not_recorded)
    False -> {
      // The id in the address may be any text, so it is not kept.
      record.keep(context, entry("turn", audit.Denied))
      Ok(False)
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

/// Their own turn, and they may still work there. An `Error`: nobody knows now.
pub fn may_read_turn(
  context: Context,
  person: Person,
  turn_id: String,
) -> Result(Bool, Nil) {
  use found <- result.try(session_of_turn(context, turn_id))
  case found {
    None -> Ok(False)
    Some(session_id) -> {
      use owner <- result.try(owner_of(context, session_id))
      case owner == person.id {
        True ->
          case may_go_on(context, session_id, owner) {
            Ok(Nil) -> Ok(True)
            Error(NotActive) | Error(KeyEnded) -> Ok(False)
            Error(Unknown) -> Error(Nil)
          }
        False -> Ok(False)
      }
    }
  }
}

/// `None` when there is no such turn.
pub fn session_of_turn(
  context: Context,
  turn_id: String,
) -> Result(Option(String), Nil) {
  case audit.events_after(context.journal, turn_id:, after: 0) {
    // Every turn begins with the event that names its session.
    Ok(page) -> Ok(option.from_result(session_of(page.events)))
    Error(audit.UnknownTurn) | Error(audit.UnknownSequence) -> Ok(None)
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
    Ok(audit.Number(_)) | Error(Nil) -> Error(Nil)
  }
}

/// The person of a session, or nobody knows now.
pub fn owner_of(context: Context, session_id: String) -> Result(String, Nil) {
  owner(context, session_id) |> result.map_error(person_answers.log_rights)
}

/// Why no engine may work for the person of a session.
pub type Obstacle {
  NotActive
  KeyEnded
  /// Nobody knows now.
  Unknown
}

/// Asked at every step of a turn. The person may be gone since they asked, may
/// have left the team of the session or have revoked the key of the program that
/// asked. A refusal is recorded here; a permission once, by `may_start_work`.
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
  context.record(access_record.work(owner, session_id, audit.Allowed))
  |> result.map_error(fn(failure) {
    access_record.not_recorded(failure)
    Unknown
  })
}

/// The owner of the session, when an engine may work for them.
fn work(context: Context, session_id: String) -> Result(String, Obstacle) {
  use owner <- result.try(
    owner_of(context, session_id) |> result.replace_error(Unknown),
  )
  let may = {
    use Nil <- result.try(may_go_on(context, session_id, owner))
    key_session.works(context, session_id, ended: KeyEnded, unknown: Unknown)
  }
  case may {
    Ok(Nil) -> Ok(owner)
    Error(NotActive as reason) | Error(KeyEnded as reason) -> {
      record.keep(context, access_record.work(owner, session_id, audit.Denied))
      Error(reason)
    }
    Error(Unknown) -> Error(Unknown)
  }
}

fn may_go_on(
  context: Context,
  session_id: String,
  owner: String,
) -> Result(Nil, Obstacle) {
  case is_active(context, owner) {
    Ok(True) -> {
      use team <- result.try(team(context, session_id))
      case team {
        None -> Ok(Nil)
        Some(scope) ->
          case context.conversations.may_use(owner, scope) {
            Ok(Nil) -> Ok(Nil)
            Error(refusal) ->
              case refusal {
                rights.NotFound | rights.Denied -> Error(NotActive)
                rights.Invalid(_)
                | rights.TeamExists
                | rights.RoleChanged
                | rights.LastAdministrator
                | rights.AdministratorExists
                | rights.TryAgain
                | rights.Failed(_) -> {
                  person_answers.log_rights(refusal)
                  Error(Unknown)
                }
              }
          }
      }
    }
    Ok(False) -> Error(NotActive)
    Error(Nil) -> Error(Unknown)
  }
}

/// The scope of the team of a session. A session without a row is personal.
pub fn team(
  context: Context,
  session_id: String,
) -> Result(Option(String), Obstacle) {
  use refusal <- result.map_error(
    context.conversations.team(session_id) |> person_answers.or_personal,
  )
  person_answers.log_rights(refusal)
  Unknown
}

fn is_active(context: Context, person_id: String) -> Result(Bool, Nil) {
  use refusal <- result.map_error(context.is_active(person_id))
  person_answers.log_people(refusal)
}

/// A key opens all files of a sandbox, so a turn gets one only for the sandbox
/// of the owner of its session, and a turn of a team only for its own. The
/// stored name may be another one: an old hub wrote the one of the local user.
/// The empty name is no sandbox: a person's own agent works without one too, the
/// agent of a team does not. While the disk of the person is busy, a turn of
/// theirs has a sandbox of its own as well.
pub fn is_own_sandbox(
  context: Context,
  session_id: String,
  turn_id: String,
  name: String,
) -> Result(Bool, Obstacle) {
  use team <- result.try(team(context, session_id))
  let of_turn = name == sessions.sandbox_operations.turn_name(turn_id)
  case team {
    Some(_) -> Ok(of_turn)
    None ->
      owner(context, session_id)
      |> result.map(fn(owner) {
        let own = option.map(context.sandbox, fn(all) { all.name_of(owner) })
        name == "" || of_turn || own == Some(name)
      })
      |> result.map_error(fn(refusal) {
        person_answers.log_rights(refusal)
        Unknown
      })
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
  case team(context, session_id), owner_of(context, session_id) {
    Ok(Some(_)), _ -> {
      refused()
      reply.problem("tool_denied", 403)
    }
    Ok(None), Ok(owner) -> next(owner)
    _, _ -> reply.problem("try_again", 503)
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
  use owner <- result.try(owner(context, name))
  use <- bool.guard(!is_local(owner), Error(rights.NotFound))
  case context.conversations.team(name) |> person_answers.or_personal {
    Ok(None) -> Ok(name)
    Ok(Some(_)) -> Error(rights.NotFound)
    Error(refusal) -> Error(refusal)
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
