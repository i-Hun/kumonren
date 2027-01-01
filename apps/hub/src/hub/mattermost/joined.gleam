//// A message of a person that a working turn took in has no turn of its own.
//// The answer of that turn answers it too, so the chat must get it.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/run_delivery.{type Run, Run}
import mattermost.{type Message}
import pog
import session_activity
import session_message
import sessions
import triggers

/// A run that took in a message of a person is not silent: they wait for an
/// answer. Another run or a woken turn that joined it is no person.
pub fn heard(
  context: Context,
  message: Message,
  run: Option(Run),
) -> Result(Option(Run), log.Postponed) {
  case run {
    None -> Ok(None)
    Some(found) -> {
      use members <- result.map(members(context.database, message))
      case list.any(members, fn(one) { !one.opens && !one.automated }) {
        True -> Some(Run(..found, report: triggers.chat))
        False -> run
      }
    }
  }
}

/// The turn whose answer goes to the chat for this post: none when another post
/// brings it, as when the turn began in the chat. A run that joined a turn has
/// nothing of its own to say.
pub fn turn(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(Run),
) -> Result(Option(sessions.Turn), log.Postponed) {
  case run {
    Some(_) -> Ok(None)
    None -> {
      use members <- result.try(members(context.database, message))
      case list.find(members, fn(one) { one.opens }) {
        Error(Nil) -> Ok(None)
        Ok(opener) -> {
          let taken =
            list.filter_map(members, fn(one) {
              case !one.opens && one.sequence < message.sequence {
                True -> Ok(one.sequence)
                False -> Error(Nil)
              }
            })
          use brought <- result.try(
            mattermost.brought(
              bot.store,
              message.session_id,
              opener.sequence,
              taken,
            )
            |> log.failed("the posts of a turn"),
          )
          case brought {
            True -> Ok(None)
            False ->
              session_message.read(
                context.database,
                session_id: message.session_id,
                sequence: opener.sequence,
              )
              |> log.failed("the turn of a message")
              |> result.map(option.then(_, fn(entry) { entry.turn }))
          }
        }
      }
    }
  }
}

fn members(
  database: pog.Connection,
  message: Message,
) -> Result(List(session_activity.TurnMessage), log.Postponed) {
  session_activity.turn_messages(database, message.session_id, message.sequence)
  |> log.failed("the messages of a turn")
}
