//// `stop` in a shared thread: it stops the turn of its sender there, and no
//// other.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/person_stop
import mattermost_rooms as rooms
import sessions

/// Stops the turn of the sender in this thread, and no other.
pub fn stop(
  context: Context,
  room: String,
  root: String,
  person: Recipient,
) -> Result(String, log.Postponed) {
  use session <- result.try(
    rooms.find_thread(context.database, room, root, person.id)
    |> log.failed("a thread"),
  )
  use running <- result.try(case session {
    None -> Ok([])
    Some(session_id) -> running(context, session_id)
  })
  use Nil <- result.map(
    list.try_each(running, fn(turn) {
      let stopped = person_stop.stop_turn(context, turn.0, turn.1)
      case stopped == Error(sessions.TurnFinished) {
        True -> Ok(Nil)
        False -> log.failed(stopped, "a stop") |> result.replace(Nil)
      }
    }),
  )
  case running {
    [] ->
      recipient.say(
        person.language,
        "Nothing is running.",
        "Сейчас ничего не выполняется.",
      )
    [_, ..] -> recipient.say(person.language, "Stopping.", "Останавливаю.")
  }
}

/// Session and turn of what runs in the conversation.
fn running(
  context: Context,
  session_id: String,
) -> Result(List(#(String, String)), log.Postponed) {
  let found = sessions.read_session(context.turns, session_id:)
  use entries <- result.map(case found == Error(sessions.UnknownSession) {
    True -> Ok([])
    False -> log.failed(found, "a session")
  })
  use entry <- list.filter_map(entries)
  case entry.turn {
    None -> Error(Nil)
    Some(sessions.Turn(turn_id:, state:)) ->
      case state {
        sessions.Running | sessions.Waiting | sessions.Stopping ->
          Ok(#(session_id, turn_id))
        sessions.Done(..) | sessions.Stopped | sessions.Failed(..) -> Error(Nil)
      }
  }
}
