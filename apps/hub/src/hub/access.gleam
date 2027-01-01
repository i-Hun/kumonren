//// May a person use a conversation or a turn. The one place that answers it, for
//// the API, the event stream and the engine that works for the person.
//// Something that a person may not use looks to them as if it did not exist.
////
//// A person knows a conversation by its name in the address. Everything after
//// the check uses the id that the check gives.
////
//// A session without an owner in `rights` belongs to the local user: it is older
//// than the people of a company, or the local user started it.

import api_keys
import audit
import delegation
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
import rights.{type SessionRight}
import sessions
import storage
import wisp.{type Response}

/// Why nobody can say now whether a person may read a turn.
pub type Undecided {
  JournalNotRead(audit.Refusal)
  RightsNotRead(rights.Refusal)
  KeyNotRead(api_keys.Trouble)
  PersonNotChecked
  NotRecorded(storage.Failure)
}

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
  conversation(context, person.id, name)
  |> answer(access_record.conversation, context, person, next)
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

/// The session behind a conversation that the person has already.
pub fn existing_conversation(
  context: Context,
  person_id: String,
  name: String,
) -> Result(String, rights.Refusal) {
  case is_local(person_id) {
    True -> local_id(context, name)
    False -> context.conversations.find(person_id, name)
  }
}

/// For everything else: the conversation is there already.
pub fn require_conversation(
  context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  existing_conversation(context, person.id, name)
  |> answer(access_record.conversation, context, person, next)
}

/// For an answer that only shows the conversation, with their own agent or with
/// that of a team.
pub fn read_conversation(
  context: Context,
  person: Person,
  team: Option(String),
  name: String,
  next: fn(String) -> Response,
) -> Response {
  let given = answer(_, access_record.reading, context, person, next)
  case team {
    None -> existing_conversation(context, person.id, name) |> given
    Some(team) -> {
      use <- require_member(context, person, team)
      context.conversations.find_team(person.id, team, name) |> given
    }
  }
}

/// The session of a turn, if the person may read it now. A stream asks this when
/// it opens, and `may_read_session` for every page: the session of a turn never
/// changes. The decision is recorded here, not at every page. An allowed one
/// that cannot be recorded is not given.
pub fn may_open_stream(
  context: Context,
  turn_id: String,
  reader: fn(Option(String)) -> Result(Option(Person), Undecided),
) -> Result(Option(String), Undecided) {
  use found <- result.try(session_of_turn(context, turn_id))
  use person <- result.try(reader(found))
  case person {
    None -> Ok(None)
    Some(person) -> open_for(context, person, turn_id, found)
  }
}

fn open_for(
  context: Context,
  person: Person,
  turn_id: String,
  found: Option(String),
) -> Result(Option(String), Undecided) {
  let entry = fn(target, outcome) {
    record.action(audit.Person(person.id), None, "turn.read", target, outcome)
  }
  use may <- result.try(case found {
    Some(session_id) -> may_read_session(context, person, session_id)
    None -> Ok(False)
  })
  case may {
    True ->
      context.record(entry("turn/" <> turn_id, audit.Allowed))
      |> access_record.logged
      |> result.replace(found)
      |> result.map_error(NotRecorded)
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
        | rights.Failed(_) -> person_answers.refused(refusal)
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
  |> answer(access_record.conversation, context, person, next)
}

/// For everything but a message: the conversation is there already.
pub fn require_team_conversation(
  context: Context,
  person: Person,
  team: String,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  use <- require_member(context, person, team)
  context.conversations.find_team(person.id, team, name)
  |> answer(access_record.conversation, context, person, next)
}

/// Their own session, they have not left and, for a team, are still a member.
/// The owner may still read a conversation after its key has ended.
pub fn may_read_session(
  context: Context,
  person: Person,
  session_id: String,
) -> Result(Bool, Undecided) {
  use right <- result.try(
    right_of(context, session_id) |> result.map_error(RightsNotRead),
  )
  use <- bool.guard(right.person != person.id, Ok(False))
  case may_go_on(context, right) {
    Ok(Nil) -> Ok(True)
    Error(NotActive) | Error(KeyEnded) -> Ok(False)
    Error(Unknown) -> Error(PersonNotChecked)
  }
}

fn session_of_turn(
  context: Context,
  turn_id: String,
) -> Result(Option(String), Undecided) {
  case audit.first_event(context.journal, turn_id:) {
    // Every turn begins with the event that names its session.
    Ok(first) -> Ok(session_of(first))
    Error(audit.UnknownTurn) | Error(audit.UnknownSequence) -> Ok(None)
    Error(audit.TryAgain as refusal) -> Error(JournalNotRead(refusal))
    Error(audit.Failed(detail:) as refusal) -> {
      wisp.log_error("audit: " <> detail)
      Error(JournalNotRead(refusal))
    }
  }
}

fn session_of(first: audit.Recorded) -> Option(String) {
  case dict.get(first.event.facts, "session_id") {
    Ok(audit.Code(session_id)) -> Some(session_id)
    Ok(audit.Number(_)) | Error(Nil) -> None
  }
}

/// The person of a session, its team and what they may use, all from one
/// moment, or nobody knows now.
pub fn right_of(
  context: Context,
  session_id: String,
) -> Result(SessionRight, rights.Refusal) {
  context.conversations.right(session_id) |> person_answers.logged_rights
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
pub fn may_work(
  context: Context,
  session_id: String,
) -> Result(SessionRight, Obstacle) {
  standing(context, session_id) |> result.map(fn(standing) { standing.right })
}

/// What `may_work` has read of a conversation, for the checks that follow it in
/// the same step. It is not kept for a later step.
pub type Standing {
  Standing(
    session_id: String,
    right: SessionRight,
    split: Option(delegation.Split),
  )
}

/// `may_work`, which also hands on the split that the conversation works for.
pub fn standing(
  context: Context,
  session_id: String,
) -> Result(Standing, Obstacle) {
  use right <- result.try(
    right_of(context, session_id) |> result.replace_error(Unknown),
  )
  let may = {
    use Nil <- result.try(may_go_on(context, right))
    key_session.works_split(
      context,
      session_id,
      ended: KeyEnded,
      unknown: Unknown,
    )
    |> result.map(Standing(session_id, right, _))
  }
  case may {
    Ok(standing) -> Ok(standing)
    Error(NotActive as reason) | Error(KeyEnded as reason) -> {
      let entry = access_record.work(right.person, session_id, audit.Denied)
      record.keep(context, entry)
      Error(reason)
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
  |> access_record.logged
  |> result.replace(right)
  |> result.replace_error(Unknown)
}

fn may_go_on(context: Context, right: SessionRight) -> Result(Nil, Obstacle) {
  case
    context.is_active(right.person) |> person_answers.logged_people,
    right.team
  {
    Ok(True), None -> Ok(Nil)
    Ok(True), Some(team) ->
      case list.contains(right.scopes, team) {
        True -> Ok(Nil)
        False -> Error(NotActive)
      }
    Ok(False), _ -> Error(NotActive)
    Error(_), _ -> Error(Unknown)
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

/// An allowed conversation is given only when `record` has written the entry.
fn answer(
  found: Result(String, rights.Refusal),
  record: fn(Context, String, Result(String, rights.Refusal)) ->
    Result(Nil, storage.Failure),
  context: Context,
  person: Person,
  next: fn(String) -> Response,
) -> Response {
  let recorded = record(context, person.id, found)
  case found, recorded {
    Ok(session_id), Ok(Nil) -> next(session_id)
    Ok(_), Error(_) -> reply.problem("try_again", 503)
    Error(refusal), _ -> person_answers.refused(refusal)
  }
}

pub fn is_local(person_id: String) -> Bool {
  person_id == people.local_user.id
}

fn new_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
