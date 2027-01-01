//// The result of a run for the thread of a team: its name, the public answer
//// and the files of the turn. Nothing else goes there: no private draft, card,
//// question or error text. The destination and the rights of the author are
//// asked again before every call, and nothing goes anywhere else.

import files
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/answer
import hub/answer_note
import hub/context.{type Context, type Mattermost}
import hub/mattermost/attachments
import hub/mattermost/log
import hub/mattermost/outbox
import hub/mattermost/recipient
import hub/run_delivery.{type Run}
import hub/thread_destination
import mattermost.{type Message}
import mattermost_rooms as rooms
import session_activity
import session_message
import sessions
import triggers

pub fn deliver(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Run,
  destination_id: String,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  let allowed = fn() { allowed(context, bot, message, run, destination_id) }
  use may <- result.try(allowed())
  use <- bool.lazy_guard(!may, fn() {
    ended(context, bot, message, run, "destination_denied")
  })
  use entry <- result.try(
    session_message.read(
      context.database,
      session_id: message.session_id,
      sequence: message.sequence,
    )
    |> log.failed("a message of a session"),
  )
  case entry {
    Some(sessions.Entry(undone: True, ..)) ->
      ended(context, bot, message, run, "taken_back")
    Some(sessions.Entry(turn: Some(turn), ..)) ->
      case turn.state {
        sessions.Done(answer:, ..) -> {
          // The answer may speak of what a person added while the agent
          // worked, and that was not written for the thread.
          use members <- result.try(
            session_activity.turn_messages(
              context.database,
              message.session_id,
              message.sequence,
            )
            |> log.failed("the messages of a turn"),
          )
          case list.all(members, fn(one) { one.opens }) {
            False ->
              ended(context, bot, message, run, "thread_joined_a_working_turn")
            True ->
              done_turn(
                context,
                bot,
                message,
                run,
                turn.turn_id,
                answer,
                still_mine,
                allowed,
              )
          }
        }
        sessions.Waiting ->
          run_delivery.record(context, run, triggers.Pending("waits_for_you"))
        sessions.Stopped -> ended(context, bot, message, run, "turn_stopped")
        sessions.Failed(..) -> ended(context, bot, message, run, "turn_failed")
        sessions.Running | sessions.Stopping -> Ok(Nil)
      }
    Some(sessions.Entry(correction: Some(sessions.Cancelled), ..)) ->
      ended(context, bot, message, run, "message_cancelled")
    Some(sessions.Entry(correction: Some(sessions.Read), ..)) ->
      ended(context, bot, message, run, "thread_joined_a_working_turn")
    Some(sessions.Entry(..)) -> Ok(Nil)
    None -> log.missing("a message of a session")
  }
}

fn allowed(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Run,
  destination_id: String,
) -> Result(Bool, log.Postponed) {
  case run.team {
    None -> Ok(False)
    Some(team) -> {
      use found <- result.try(
        thread_destination.allowed(
          context,
          person_id: message.person_id,
          team:,
          id: destination_id,
        )
        |> log.failed("a thread destination"),
      )
      case found {
        None -> Ok(False)
        Some(destination) -> {
          use owner <- result.map(
            access.owner(context, message.session_id)
            |> log.failed("the owner of a session"),
          )
          owner == message.person_id
          && destination.surface == mattermost.conversation(bot.api.surface)
          && rooms.address(destination.room, destination.root)
          == message.channel_id
        }
      }
    }
  }
}

fn done_turn(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Run,
  turn_id: String,
  stored: String,
  still_mine: fn() -> Bool,
  allowed: fn() -> Result(Bool, log.Postponed),
) -> Result(Nil, log.Postponed) {
  // The notes of the hub may quote a question: only the agent's answer goes.
  use display <- result.try(
    answer_note.for_display(context.database, turn_id, stored)
    |> log.failed("an answer"),
  )
  let said =
    answer.personal(display.original) |> result.unwrap(display.original)
  use <- bool.lazy_guard(run_delivery.is_nothing(run, said), fn() {
    use Nil <- result.try(run_delivery.record(context, run, triggers.Silent))
    done(bot, message)
  })
  // Read before anything is sent: an unread list is not a turn without files.
  use given <- result.try(attachments.of_turn(context, message, turn_id))
  let language = recipient.of(context.database, message.person_id).language
  let surface = bot.api.surface
  let text =
    mattermost.code_block(surface, run.name)
    <> "\n"
    <> mattermost.code_block(surface, said)
  let sent =
    outbox.result_text_while(
      bot,
      message,
      recipient.limit(language, text),
      still_mine,
      allowed,
    )
  case sent {
    Ok(True) ->
      case given {
        [] -> {
          use Nil <- result.try(run_delivery.record(
            context,
            run,
            triggers.Delivered,
          ))
          done(bot, message)
        }
        _ -> post_given(context, bot, message, run, given, allowed)
      }
    Ok(False) -> ended(context, bot, message, run, "destination_denied")
    // Another hub has it now.
    Error(log.Elsewhere) -> Error(log.Elsewhere)
    Error(log.NotTaken(for_good: True)) ->
      ended(context, bot, message, run, "not_sent")
    Error(log.NotTaken(for_good: False) as postponed)
    | Error(log.Waiting as postponed)
    | Error(log.NoAnswer as postponed)
    | Error(log.StepFailed(..) as postponed) ->
      case run_delivery.not_sent(context, run) {
        True -> ended(context, bot, message, run, "not_sent")
        False -> Error(postponed)
      }
  }
}

/// One attempt, after the answer. The message is done first, so no file is
/// posted twice; until the files are there the run says they are not confirmed,
/// which is what a restart leaves.
fn post_given(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Run,
  given: List(files.File),
  allowed: fn() -> Result(Bool, log.Postponed),
) -> Result(Nil, log.Postponed) {
  use Nil <- result.try(ended(context, bot, message, run, "files_unconfirmed"))
  let missing =
    attachments.post_files(context, bot, message, given, fn() {
      allowed() == Ok(True)
    })
  use <- bool.lazy_guard(missing == [], fn() {
    run_delivery.record(context, run, triggers.Delivered)
  })
  let why = case allowed() {
    Ok(False) -> "destination_denied"
    Ok(True) | Error(_) -> "files_not_sent"
  }
  run_delivery.record(context, run, triggers.Failed(why))
}

fn ended(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Run,
  why: String,
) -> Result(Nil, log.Postponed) {
  use Nil <- result.try(run_delivery.record(context, run, triggers.Failed(why)))
  done(bot, message)
}

fn done(bot: Mattermost, message: Message) -> Result(Nil, log.Postponed) {
  mattermost.done(bot.store, message.post_id) |> log.failed("a result")
}
