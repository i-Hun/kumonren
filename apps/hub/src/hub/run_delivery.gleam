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
import hub/context.{type Context, type Mattermost}
import hub/mattermost/home
import hub/mattermost/log
import hub/message_intake
import hub/thread_admission
import mattermost
import mattermost_notice
import pog
import rights
import sessions
import storage
import triggers

/// What the agent answers when a run that reports only news has none.
const nothing = "NOTHING TO REPORT"

/// Part of the message of a run that reports only news.
pub const ask_for_silence =
  "\n\nIf there is nothing to report, answer with exactly: " <> nothing

/// How long a result that the chat does not take is sent again.
const gives_up_after_seconds = 21_600

const prefix = "run-"

/// The run behind a post of the chat.
pub type Run {
  Run(
    trigger_id: String,
    slot: Int,
    name: String,
    team: Option(String),
    report: triggers.Report,
    destination: Option(String),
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

/// Settles a still-due run while intake holds the session and run locks.
pub fn finish_admission(
  transaction: pog.Connection,
  waiting: triggers.Waiting,
  name: String,
  session_id: String,
  message: String,
  receipt: sessions.Receipt,
  chats: List(context.Mattermost),
) -> Result(Nil, sessions.Refusal) {
  use refused <- result.try(prior_refusal(transaction, session_id, receipt))
  case refused {
    Some(code) ->
      triggers.end(transaction, waiting, triggers.Refused(code), None)
    None -> {
      use Nil <- result.try(case waiting.script {
        None -> Ok(Nil)
        Some(_) ->
          triggers.bind(
            transaction,
            waiting.trigger_id,
            waiting.slot,
            session_id,
            message,
          )
      })
      use delivery <- result.try(
        start(transaction, waiting, session_id, receipt.sequence, chats:)
        |> result.replace_error(storage.Unavailable),
      )
      triggers.end(transaction, waiting, triggers.Sent(name), delivery)
    }
  }
  |> result.map_error(message_intake.failed)
}

fn prior_refusal(
  transaction: pog.Connection,
  session_id: String,
  receipt: sessions.Receipt,
) -> Result(Option(String), sessions.Refusal) {
  case receipt {
    sessions.Accepted(_) -> Ok(None)
    sessions.Replayed(sequence) -> {
      // Before atomic admission a cancelled inbox message could leave a due run.
      use entries <- result.map(sessions.read_session(
        sessions.postgres_turns(transaction),
        session_id:,
      ))
      case list.find(entries, fn(entry) { entry.sequence == sequence }) {
        Ok(entry) if entry.correction == Some(sessions.Cancelled) ->
          Some("message_cancelled")
        Ok(_) -> None
        Error(Nil) -> Some("conversation_gone")
      }
    }
  }
}

/// Queues the chat result in the same transaction as inbox admission. The
/// poller sends it later, after the message and run have both committed.
fn start(
  transaction: pog.Connection,
  waiting: triggers.Waiting,
  session_id: String,
  sequence: Int,
  chats chats: List(context.Mattermost),
) -> Result(Option(triggers.Delivery), NotKept) {
  let post = prefix <> waiting.trigger_id <> "-" <> int.to_string(waiting.slot)
  case waiting.report == triggers.kept, waiting.destination, chats {
    True, _, _ -> Ok(None)
    False, Some(destination), _ ->
      thread_admission.queue(
        transaction,
        waiting,
        destination,
        post:,
        session_id:,
        sequence:,
        chats:,
      )
      |> result.map(Some)
      |> result.replace_error(NotKept)
    False, None, [] -> Ok(Some(triggers.Failed("no_chat")))
    False, None, _ -> {
      // The same chats, read and written within the admission.
      let chats =
        list.map(chats, fn(bot) {
          context.Mattermost(
            ..bot,
            store: mattermost.postgres(transaction, bot.api.surface),
          )
        })
      use chat <- result.try(
        home.among(chats, waiting.person_id) |> result.replace_error(NotKept),
      )
      case chat {
        None -> Ok(Some(triggers.Failed("chat_not_linked")))
        Some(home.Home(bot:, account:, channel:)) ->
          mattermost.accepted(
            bot.store,
            post,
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
          destination: found.destination,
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
    ["run", trigger_id, slot] -> numbered(trigger_id, slot)
    // A run started by hand has a number below zero.
    ["run", trigger_id, "", slot] -> numbered(trigger_id, "-" <> slot)
    _ -> Error(NotARun)
  }
}

fn numbered(
  trigger_id: String,
  slot: String,
) -> Result(#(String, Int), NotARun) {
  int.parse(slot)
  |> result.map(fn(slot) { #(trigger_id, slot) })
  |> result.replace_error(NotARun)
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

/// Whether what did not go is given up: the chat will never take it, or has not
/// for too long. A send that waits for something else is not.
pub fn given_up(
  context: Context,
  bot: Mattermost,
  message: mattermost.Message,
  run: Option(Run),
  postponed: log.Postponed,
) -> Result(Bool, log.Postponed) {
  case postponed {
    log.NotTaken(for_good: True, ..) -> Ok(True)
    log.NotTaken(card:, for_good: False) -> {
      use Nil <- result.try(case run {
        Some(run) -> record(context, run, triggers.Pending("not_sent"))
        None -> Ok(Nil)
      })
      mattermost_notice.not_taken(bot.store, message.post_id, card)
      |> log.failed("a result")
      |> result.map(fn(seconds) { seconds > gives_up_after_seconds })
    }
    log.Waiting | log.Elsewhere | log.NoAnswer | log.StepFailed(..) -> Ok(False)
  }
}
