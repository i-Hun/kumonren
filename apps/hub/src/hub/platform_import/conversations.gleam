//// The conversations of the file. Each message with its answer becomes a turn
//// that is done, in a conversation of its person.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/platform_import/file
import hub/platform_import/part.{
  type Known, type Part, type People, type Reason, type Stopped, Broke, Part,
  Reason, Stopped, Undo,
}
import hub/platform_import/report.{type Entry, LeftOut, Moved, Present}
import people
import pog
import rights
import session_activity
import session_imports
import sessions

/// What a conversation that is written needs.
type Place {
  Place(source: String, model: String, now: Timestamp)
}

pub fn run(
  transaction: pog.Connection,
  file: file.File,
  known: People,
  model: String,
) -> Result(Part, Stopped) {
  let place = Place(file.source, model, timestamp.system_time())
  use parts <- result.map(
    list.try_map(
      part.once(file.conversations, fn(found) { found.id }),
      fn(record) {
        let #(conversation, repeated) = record
        let out = left_out(conversation, _)
        use <- bool.guard(repeated, Ok(out(part.twice)))
        case part.person(known, conversation.person) {
          Error(Reason(reason)) -> Ok(out(reason))
          Ok(person) -> of(transaction, place, conversation, person)
        }
      },
    ),
  )
  part.join(parts)
}

/// The conversation and all its messages for one reason.
fn left_out(conversation: file.Conversation, reason: String) -> Part {
  let messages =
    list.map(conversation.messages, fn(message) {
      message_entry(conversation, message, LeftOut(reason))
    })
  Part([entry(conversation, LeftOut(reason)), ..messages], [])
}

fn entry(conversation: file.Conversation, fate: report.Fate) -> Entry {
  part.entry(report.Conversations, conversation.id, fate)
}

fn message_entry(
  conversation: file.Conversation,
  message: file.Message,
  fate: report.Fate,
) -> Entry {
  report.Entry(
    report.Messages,
    part.quoted(message.id) <> " of " <> part.quoted(conversation.id),
    fate,
  )
}

fn of(
  transaction: pog.Connection,
  place: Place,
  conversation: file.Conversation,
  person: Known,
) -> Result(Part, Stopped) {
  use team <- result.try(missing_team(transaction, conversation.team))
  case team, conversation.messages {
    Some(Reason(reason)), _ -> Ok(left_out(conversation, reason))
    None, [] -> Ok(left_out(conversation, "it has no messages"))
    None, [_, ..] -> {
      // A conversation of which nothing can be moved leaves no trace.
      use written <- result.map(
        part.part(transaction, fn(transaction) {
          use session_id <- result.try(open(
            transaction,
            place,
            conversation,
            person,
          ))
          write(transaction, place, conversation, person, session_id)
        }),
      )
      case written {
        Ok(written) -> written
        Error(Nothing(reason:)) -> left_out(conversation, reason)
        Error(NoMessage(entries:)) ->
          Part(
            [
              entry(
                conversation,
                LeftOut("none of its messages could be moved"),
              ),
              ..entries
            ],
            [],
          )
      }
    }
  }
}

/// Why a conversation as a whole is taken back.
type Unwritten {
  Nothing(reason: String)
  NoMessage(entries: List(Entry))
}

/// Why its team keeps a conversation from being moved, none without one.
fn missing_team(
  transaction: pog.Connection,
  team: Option(String),
) -> Result(Option(Reason), Stopped) {
  case team {
    None -> Ok(None)
    Some(team) -> {
      use exists <- result.map(part.scope_exists(transaction, "team/" <> team))
      case exists {
        True -> None
        False -> Some(part.no_team(team))
      }
    }
  }
}

fn refused_right(refusal: rights.Refusal) -> Stopped {
  Stopped("rights: " <> string.inspect(refusal))
}

/// The session of the conversation: the one that an earlier import made, or a
/// new one.
fn open(
  transaction: pog.Connection,
  place: Place,
  conversation: file.Conversation,
  person: Known,
) -> Result(String, part.Undo(Unwritten)) {
  let store = rights.postgres(transaction)
  let id = part.key(place.source, ["conversation", conversation.id])
  let name = option.lazy_unwrap(conversation.name, fn() { "import-" <> id })
  let taken =
    Undo(Nothing("its person has another conversation of this name here"))
  let opened = fn(found: Result(String, rights.Refusal), wanted: String) {
    case found {
      Ok(found) ->
        case found == wanted {
          True -> Ok(found)
          False -> Error(taken)
        }
      Error(rights.NotFound) ->
        Error(Undo(Nothing("its session is another person's here")))
      Error(rights.Invalid(_)) ->
        Error(Undo(Nothing("its name is not allowed here")))
      Error(rights.Denied as refusal)
      | Error(rights.TeamExists as refusal)
      | Error(rights.RoleChanged as refusal)
      | Error(rights.LastAdministrator as refusal)
      | Error(rights.AdministratorExists as refusal)
      | Error(rights.TryAgain as refusal)
      | Error(rights.Failed(..) as refusal) ->
        Error(Broke(refused_right(refusal)))
    }
  }
  case conversation.team {
    Some(team) ->
      rights.open_team_session(
        store,
        person: person.id,
        team:,
        name:,
        new_id: id,
      )
      |> opened(id)
    None ->
      case person.id == people.local_user.id {
        // The local user knows a conversation by the id of its session.
        True ->
          case rights.session_owner(store, session_id: name) {
            Error(rights.NotFound) -> Ok(name)
            Ok(_) -> Error(taken)
            Error(rights.Invalid(_) as refusal)
            | Error(rights.Denied as refusal)
            | Error(rights.TeamExists as refusal)
            | Error(rights.RoleChanged as refusal)
            | Error(rights.LastAdministrator as refusal)
            | Error(rights.AdministratorExists as refusal)
            | Error(rights.TryAgain as refusal)
            | Error(rights.Failed(..) as refusal) ->
              Error(Broke(refused_right(refusal)))
          }
        False ->
          rights.open_session(store, person: person.id, name:, new_id: id)
          |> opened(id)
      }
  }
}

fn write(
  transaction: pog.Connection,
  place: Place,
  conversation: file.Conversation,
  person: Known,
  session_id: String,
) -> Result(Part, part.Undo(Unwritten)) {
  let sandbox_name = case conversation.team {
    Some(_) -> sessions.per_turn_sandbox
    None -> person.id
  }
  use entries <- result.try(
    list.try_map(
      part.once(conversation.messages, fn(message) { message.id }),
      fn(record) {
        let #(message, repeated) = record
        let kept = message_entry(conversation, message, _)
        case repeated, timestamp.compare(message.at, place.now) {
          True, _ -> Ok(kept(LeftOut(part.twice)))
          False, order.Gt -> Ok(kept(LeftOut("its time is in the future")))
          False, order.Lt | False, order.Eq ->
            add(
              transaction,
              place,
              conversation,
              message,
              session_id,
              sandbox_name,
            )
            |> result.map(kept)
            |> result.map_error(Broke)
        }
      },
    ),
  )
  let moved = list.any(entries, fn(entry) { entry.fate == Moved })
  let present = list.any(entries, fn(entry) { entry.fate == Present })
  case moved, present {
    False, False -> Error(Undo(NoMessage(entries)))
    True, _ | _, True -> {
      // Without a name of a model nobody could write on in the conversation.
      use _ <- result.try(
        sessions.bind_model(transaction, session_id:, model: place.model)
        |> result.map_error(fn(refusal) { Broke(refused_session(refusal)) }),
      )
      let new = !present
      use notes <- result.map(case new {
        True ->
          title(transaction, conversation, session_id)
          |> result.map_error(Broke)
        False -> Ok([])
      })
      let fate = case new {
        True -> Moved
        False -> Present
      }
      Part([entry(conversation, fate), ..entries], notes)
    }
  }
}

/// One message with its answer, or why it is left out.
fn add(
  transaction: pog.Connection,
  place: Place,
  conversation: file.Conversation,
  message: file.Message,
  session_id: String,
  sandbox_name: String,
) -> Result(report.Fate, Stopped) {
  let id = part.key(place.source, ["message", conversation.id, message.id])
  use written <- result.map(
    part.part(transaction, fn(transaction) {
      use receipt <- result.try(
        session_imports.exchange(
          transaction,
          session_id:,
          id:,
          text: message.text,
          answer: message.answer,
          sandbox_name:,
          at: message.at,
        )
        |> result.map_error(unwritten),
      )
      case receipt {
        sessions.Replayed(_) -> Ok(Present)
        sessions.Accepted(_) ->
          case session_imports.written_here(transaction, session_id:) {
            Ok(False) -> Ok(Moved)
            // Its place would be after what was written here.
            Ok(True) -> Error(Undo("somebody has written there since"))
            Error(refusal) -> Error(unwritten(refusal))
          }
      }
    }),
  )
  case written {
    Ok(fate) -> fate
    Error(reason) -> LeftOut(reason)
  }
}

fn unwritten(refusal: sessions.Refusal) -> part.Undo(String) {
  case refusal {
    sessions.EmptyText -> Undo("its text is empty")
    sessions.EmptyAnswer -> Undo("it has no answer")
    sessions.NullCharacter -> Undo("it holds the null character")
    sessions.TextTooLong(limit:) ->
      Undo("it is longer than " <> string.inspect(limit) <> " characters")
    sessions.RequestKeyReused -> Undo("its text differs from what is here")
    sessions.InvalidSessionId -> Undo("its name is not allowed here")
    sessions.InvalidRequestKey
    | sessions.InvalidTurnId
    | sessions.InvalidClaimKey
    | sessions.InvalidCode
    | sessions.InvalidSandboxName
    | sessions.InvalidClaimNumber
    | sessions.InvalidLease
    | sessions.InvalidSequence
    | sessions.ModelNotSelected
    | sessions.OtherModel
    | sessions.OtherAgent
    | sessions.ModelUnavailable
    | sessions.AgentQuarantined
    | sessions.SharedConversation
    | sessions.TurnIdReused
    | sessions.UnknownMessage
    | sessions.UnknownTurn
    | sessions.UnknownSession
    | sessions.NotClaimed
    | sessions.ClaimLost
    | sessions.TurnFinished
    | sessions.TurnStopped
    | sessions.StopNotRequested
    | sessions.ClaimFinished
    | sessions.TryAgain
    | sessions.StoreDefect(_) -> Broke(refused_session(refusal))
  }
}

fn refused_session(refusal: sessions.Refusal) -> Stopped {
  Stopped("sessions: " <> string.inspect(refusal))
}

fn title(
  transaction: pog.Connection,
  conversation: file.Conversation,
  session_id: String,
) -> Result(List(String), Stopped) {
  case conversation.title {
    None -> Ok([])
    Some(text) ->
      case session_activity.title(text) {
        None ->
          Ok([
            "conversation "
            <> part.quoted(conversation.id)
            <> " was moved without its title: it is not one line of up to 200"
            <> " characters",
          ])
        Some(title) ->
          session_activity.rename(transaction, session_id, title)
          |> result.replace([])
          |> result.map_error(fn(failure) {
            Stopped("title: " <> string.inspect(failure))
          })
      }
  }
}
