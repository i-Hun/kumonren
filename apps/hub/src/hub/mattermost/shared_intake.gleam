//// The common intake of a shared chat. The transport supplies a mention and,
//// only when its sender can start, the words of its thread.

import audit
import gleam/bool
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access_record
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/message
import hub/mattermost/recipient.{type Recipient}
import hub/mattermost/shared_approval
import hub/mattermost/shared_files
import hub/mattermost/shared_stop
import hub/message_intake
import hub/record
import mattermost
import mattermost_cards as cards
import mattermost_rooms as rooms
import people
import session_activity

pub type Mention {
  Mention(
    room: String,
    root: String,
    address: String,
    id: String,
    sender: String,
    written_ms: Int,
    request: String,
    human: fn() -> Result(Bool, log.Postponed),
    /// The files of the mention post itself, never of another one.
    files: fn() -> Result(List(mattermost.File), mattermost.ApiFailure),
    /// Takes the lines of those files.
    input: fn(List(String)) -> Result(String, log.Postponed),
  )
}

pub fn handle(
  context: Context,
  bot: Mattermost,
  mention: Mention,
) -> Result(Nil, log.Postponed) {
  handle_with(context, bot, mention, fn(_, _) { None })
}

/// Only the Mattermost channel poller gives this a voice action. It is chosen
/// and run after the same written-post authorization and replay checks.
pub fn handle_with(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  command: fn(Mention, Recipient) -> option.Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  use before <- result.try(
    mattermost.is_handled(bot.store, mention.id) |> log.failed("a post"),
  )
  use <- bool.guard(before, Ok(Nil))
  use open <- result.try(
    rooms.open(context.database, mention.room) |> log.failed("a shared channel"),
  )
  case open {
    Some(open) if mention.written_ms >= open.since_ms ->
      linked(context, bot, mention, open, command)
    Some(_) | None -> Ok(Nil)
  }
}

fn linked(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  open: rooms.Open,
  command: fn(Mention, Recipient) -> option.Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  use human <- result.try(mention.human())
  use <- bool.guard(!human, Ok(Nil))
  use person <- result.try(
    mattermost.person_of(bot.store, mention.sender)
    |> log.failed("the link of an account"),
  )
  case person {
    None ->
      turn_away(
        context,
        bot,
        mention,
        audit.Anonymous,
        "Your account is not linked to Kumonren. Open the page /app/mattermost"
          <> " of Kumonren, get a link code and send it to me in a direct"
          <> " message as `link <code>`.",
      )
    Some(person) -> {
      let person = recipient.of(context.database, person)
      use allowed <- result.try(may_start(context, person.id))
      case allowed {
        True -> started(context, bot, mention, person, open, command)
        False ->
          turn_away(
            context,
            bot,
            mention,
            audit.Person(person.id),
            recipient.cannot_answer_here(person.language),
          )
      }
    }
  }
}

/// An answer to a waiting card needs no turn.
fn started(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
  open: rooms.Open,
  command: fn(Mention, Recipient) -> option.Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  use answered <- result.try(shared_approval.answer(
    context,
    bot.api.surface,
    mention.room,
    mention.root,
    mention.request,
    mention.written_ms,
    person,
    open.approval,
  ))
  case answered {
    Some(answered) -> answer(context, bot, mention, answered)
    None ->
      case command(mention, person) {
        None -> asked(context, bot, mention, person, open.files)
        Some(run) -> {
          use _ <- result.map(mark(bot, mention))
          run()
        }
      }
  }
}

/// Marked, then the card forgotten, then the reply: never done twice.
fn answer(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  answered: shared_approval.Answered,
) -> Result(Nil, log.Postponed) {
  use Nil <- result.try(mark(bot, mention))
  use Nil <- result.map(case answered.forget {
    None -> Ok(Nil)
    Some(session_id) ->
      cards.drop(context.database, session_id) |> log.failed("a card")
  })
  reply_once(bot, mention, answered.reply)
}

/// Whether a linked person may start now, without disclosing the reason.
pub fn may_start(
  context: Context,
  person: String,
) -> Result(Bool, log.Postponed) {
  use active <- result.try(
    context.is_active(person) |> log.failed("whether a person is active"),
  )
  use <- bool.guard(!active, Ok(False))
  case context.may_start(person) {
    Ok(people.MayStart) -> Ok(True)
    Ok(people.AskAgain) -> Error(log.Waiting)
    Ok(people.NoAnswer(..))
    | Error(people.NotSignedIn)
    | Error(people.PersonDisabled) -> Ok(False)
    Error(people.TryAgain(..) as refusal)
    | Error(people.AttemptRefused as refusal)
    | Error(people.ProviderRefused(..) as refusal)
    | Error(people.AwaitingApproval as refusal)
    | Error(people.UnknownPerson as refusal)
    | Error(people.LocalUser as refusal)
    | Error(people.Failed(..) as refusal) ->
      log.failed(Error(refusal), "whether a person may start")
  }
}

fn asked(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
  takes_files: Bool,
) -> Result(Nil, log.Postponed) {
  case mattermost.command(mention.request) {
    mattermost.Stop -> {
      use said <- result.try(shared_stop.stop(
        context,
        mention.room,
        mention.root,
        person,
      ))
      settle(bot, mention, said)
    }
    mattermost.Message -> accept(context, bot, mention, person, takes_files)
    mattermost.Link(_)
    | mattermost.Approve(_)
    | mattermost.Deny(_)
    | mattermost.Word(_)
    | mattermost.Start ->
      settle(
        bot,
        mention,
        recipient.say(
          person.language,
          "Only `stop` works in a channel. Send other commands to me in a direct message.",
          "В канале работает только `stop`. Остальные команды отправляйте мне в личные сообщения.",
        ),
      )
  }
}

fn accept(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
  takes_files: Bool,
) -> Result(Nil, log.Postponed) {
  use session_id <- result.try(open_thread(
    context,
    mention.room,
    mention.root,
    person.id,
  ))
  let key = "mm-" <> mention.id
  // A post accepted before keeps its message: the thread may have grown since.
  use earlier <- result.try(
    session_activity.received(context.database, session_id, key)
    |> log.failed("an earlier message"),
  )
  use outcome <- result.try(case earlier {
    Some(sequence) -> Ok(Accepted(sequence))
    None -> {
      use read <- result.try(case takes_files {
        False -> Ok(shared_files.Read([]))
        True ->
          shared_files.read(
            context,
            bot,
            person,
            mention.files,
            mention.written_ms,
          )
      })
      case read {
        shared_files.Refused(reason) -> Ok(Turned(reason))
        shared_files.Read(lines) -> {
          use text <- result.try(mention.input(lines))
          submit(context, session_id, key, text, mention.request, person)
        }
      }
    }
  })
  case outcome {
    Accepted(sequence) ->
      mattermost.accepted(
        bot.store,
        mention.id,
        mention.address,
        mention.sender,
        person.id,
        session_id,
        sequence,
      )
      |> log.failed("a message")
    Turned(reply) -> settle(bot, mention, reply)
  }
}

/// What became of the request: the sequence of the message, or the words that
/// refuse it.
type Submitted {
  Accepted(sequence: Int)
  Turned(reply: String)
}

fn submit(
  context: Context,
  session_id: String,
  key: String,
  text: String,
  request: String,
  person: Recipient,
) -> Result(Submitted, log.Postponed) {
  let choice =
    message_intake.Choice(message_intake.SharedThread(request), None, None)
  case context.accept_with_choice(session_id, key, text, person.id, choice) {
    Ok(receipt) -> Ok(Accepted(receipt.sequence))
    Error(reason) ->
      message.shared_refusal(person.language, reason) |> result.map(Turned)
  }
}

/// The conversation of this sender in this thread. It is marked as shared
/// before it exists, so it never takes a message as an ordinary one.
pub fn open_thread(
  context: Context,
  room: String,
  root: String,
  person: String,
) -> Result(String, log.Postponed) {
  let id = message_intake.new_turn_id()
  let id = case string.starts_with(root, "call-") {
    True -> "call-" <> id
    False -> id
  }
  use session_id <- result.try(
    rooms.thread(context.database, room, root, person, id)
    |> log.failed("a thread"),
  )
  let found =
    context.conversations.open(person, "thread-" <> session_id, session_id)
  use _ <- result.try(
    access_record.conversation(context, person, found)
    |> log.failed("the access to the conversation"),
  )
  use opened <- result.try(found |> log.failed("the conversation"))
  case opened == session_id {
    True -> Ok(session_id)
    False -> log.missing("the conversation of a thread")
  }
}

fn turn_away(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  actor: audit.Actor,
  reply: String,
) -> Result(Nil, log.Postponed) {
  use Nil <- result.map(settle(bot, mention, reply))
  let chat = mattermost.conversation(bot.api.surface)
  record.keep(
    context,
    record.action(actor, None, chat <> ".post", chat, audit.Denied),
  )
}

/// Stored before the reply, so it is never done twice.
fn settle(
  bot: Mattermost,
  mention: Mention,
  reply: String,
) -> Result(Nil, log.Postponed) {
  use Nil <- result.map(mark(bot, mention))
  reply_once(bot, mention, reply)
}

fn reply_once(bot: Mattermost, mention: Mention, reply: String) -> Nil {
  let _ =
    bot.api.send(mention.address, reply, [])
    |> result.map_error(mattermost.api_failure_to_string)
    |> log.failed("a reply")
  Nil
}

fn mark(bot: Mattermost, mention: Mention) -> Result(Nil, log.Postponed) {
  mattermost.handled(bot.store, mention.id, mention.address, mention.sender)
  |> log.failed("a post")
}
