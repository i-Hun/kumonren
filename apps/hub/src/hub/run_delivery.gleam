//// The result of a run of a trigger in the chat of its person, the one
//// where they wrote last. The
//// message of the run is kept as a post of the chat that waits for its result,
//// so the pass that brings results back sends it. What became of it
//// is kept with the run, where the person sees it.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/mattermost/home
import hub/mattermost/log
import mattermost
import pog
import rights
import triggers

/// What the agent answers when a run that reports only news has none.
const nothing = "NOTHING TO REPORT"

/// Part of the message of a run that reports only news.
pub const ask_for_silence =
  "\n\nIf there is nothing to report, answer with exactly: " <> nothing

/// How long a result that the chat does not take is sent again.
pub const gives_up_after_seconds = 21_600

const prefix = "run-"

/// The run behind a post of the chat.
pub type Run {
  Run(
    trigger_id: String,
    slot: Int,
    name: String,
    team: Option(String),
    report: triggers.Report,
  )
}

/// Why this person cannot get reports in the chat now.
pub type NotReady {
  /// A fixed code.
  NotReady(code: String)
  NotRead
}

/// Asked before a trigger is made that reports to the chat.
pub fn ready(
  context: Context,
  person_id: String,
  report: triggers.Report,
) -> Result(Nil, NotReady) {
  case report == triggers.kept, context.chats {
    True, _ -> Ok(Nil)
    False, [] -> Error(NotReady("no_chat"))
    False, _ ->
      case home.of(context, person_id) {
        Ok(Some(_)) -> Ok(Nil)
        Ok(None) -> Error(NotReady("chat_not_linked"))
        Error(_) -> Error(NotRead)
      }
  }
}

/// The chat could not be read or written: worth another try.
pub type NotKept {
  NotKept
}

/// Has the result of the message `sequence` of this session sent to the chat,
/// and says what became of that so far: none when the trigger keeps its results.
pub fn start(
  context: Context,
  waiting: triggers.Waiting,
  session_id: String,
  sequence: Int,
) -> Result(Option(triggers.Delivery), NotKept) {
  case waiting.report == triggers.kept, context.chats {
    True, _ -> Ok(None)
    False, [] -> Ok(Some(triggers.Failed("no_chat")))
    False, _ -> {
      use chat <- result.try(
        home.of(context, waiting.person_id) |> result.replace_error(NotKept),
      )
      case chat {
        None -> Ok(Some(triggers.Failed("chat_not_linked")))
        Some(home.Home(bot:, account:, channel:)) ->
          mattermost.accepted(
            bot.store,
            prefix <> waiting.trigger_id <> "-" <> int.to_string(waiting.slot),
            channel,
            account,
            waiting.person_id,
            session_id,
            sequence,
          )
          |> result.replace(Some(triggers.Pending("")))
          |> result.replace_error(NotKept)
      }
    }
  }
}

/// Has the answer to a woken turn sent to the chat when the turn is
/// in the conversation of the chat of its person.
pub fn woken(
  context: Context,
  wake_id: String,
  person_id: String,
  session_id: String,
  sequence: Int,
) -> Result(Nil, NotKept) {
  use place <- result.try(place(context, person_id, session_id))
  told(context.database, place, "wake-" <> wake_id, sequence)
}

/// The chat whose conversation a session is, and whose person it answers.
pub opaque type Place {
  Place(
    surface: mattermost.Surface,
    account: String,
    channel: String,
    person_id: String,
    session_id: String,
  )
}

/// None when the session is no conversation of a chat of its person.
pub fn place(
  context: Context,
  person_id: String,
  session_id: String,
) -> Result(Option(Place), NotKept) {
  use found, bot <- list.try_fold(context.chats, None)
  use <- bool.guard(found != None, Ok(found))
  let name = mattermost.conversation(bot.api.surface)
  case access.existing_conversation(context, person_id, name) {
    Ok(found) if found == session_id ->
      mattermost.chat_of(bot.store, person_id)
      |> result.map(
        option.map(_, fn(chat) {
          Place(bot.api.surface, chat.0, chat.1, person_id, session_id)
        }),
      )
      |> result.replace_error(NotKept)
    Ok(_) | Error(rights.NotFound) -> Ok(None)
    Error(rights.TryAgain)
    | Error(rights.Denied)
    | Error(rights.Invalid(..))
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists)
    | Error(rights.Failed(..)) -> Error(NotKept)
  }
}

/// Has the answer to the message `sequence` sent there. `key` names the
/// message for good. It may be a part of the transaction of the message.
pub fn told(
  database: pog.Connection,
  place: Option(Place),
  key: String,
  sequence: Int,
) -> Result(Nil, NotKept) {
  case place {
    None -> Ok(Nil)
    Some(Place(surface:, account:, channel:, person_id:, session_id:)) ->
      mattermost.accepted(
        mattermost.postgres(database, surface),
        key,
        channel,
        account,
        person_id,
        session_id,
        sequence,
      )
      |> result.replace_error(NotKept)
  }
}

/// The run of a post, none for a post that a person wrote.
pub fn of(
  context: Context,
  post_id: String,
) -> Result(Option(Run), log.Postponed) {
  case parts(post_id) {
    Error(NotARun) -> Ok(None)
    Ok(#(trigger_id, slot)) -> {
      use found <- result.map(
        triggers.reported(context.database, trigger_id) |> log.failed("a run"),
      )
      option.map(found, fn(found) {
        Run(
          trigger_id:,
          slot:,
          name: found.name,
          team: found.team,
          report: found.report,
        )
      })
    }
  }
}

/// The post is one that a person wrote.
type NotARun {
  NotARun
}

fn parts(post_id: String) -> Result(#(String, Int), NotARun) {
  case string.split(post_id, "-") {
    ["run", trigger_id, slot] ->
      int.parse(slot)
      |> result.map(fn(slot) { #(trigger_id, slot) })
      |> result.replace_error(NotARun)
    _ -> Error(NotARun)
  }
}

/// Whether this answer of the run is not to be sent.
pub fn is_nothing(run: Run, answer: String) -> Bool {
  let said = string.uppercase(string.trim(answer))
  run.report == triggers.chat_if_news
  && { said == "" || said == nothing || said == nothing <> "." }
}

pub fn record(
  context: Context,
  run: Run,
  delivery: triggers.Delivery,
) -> Result(Nil, log.Postponed) {
  triggers.deliver(
    context.database,
    trigger_id: run.trigger_id,
    slot: run.slot,
    delivery:,
  )
  |> log.failed("the delivery of a run")
}

/// A send that did not work. `True` when it has not worked for so long that it
/// is given up.
pub fn not_sent(context: Context, run: Run) -> Bool {
  let seconds =
    triggers.failing(context.database, run.trigger_id, run.slot, "not_sent")
    |> log.failed("the delivery of a run")
  case seconds {
    Ok(seconds) -> seconds > gives_up_after_seconds
    Error(_) -> False
  }
}
