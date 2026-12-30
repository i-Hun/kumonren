//// Call workers start only from accepted written commands in polled
//// Mattermost posts. There is at most one local worker per channel.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string
import hub/context.{type Context, type Mattermost}
import hub/mattermost/calls/api.{Server}
import hub/mattermost/calls/exchange.{type Call, Call, Refused}
import hub/mattermost/calls/policy
import hub/mattermost/calls/room
import hub/mattermost/recipient.{type Recipient}
import hub/mattermost/settings.{type Settings}
import hub/mattermost/shared_intake.{type Mention}
import hub/record
import mattermost

pub type Config {
  Config(path: String, server: api.Server)
}

pub fn configured(
  get: fn(String) -> Option(String),
  chat: Option(Settings),
) -> Option(Config) {
  case chat {
    Some(settings.Mattermost(url:, token:)) -> {
      use path <- option.then(get("KUMONREN_MATTERMOST_CALLS_WORKER"))
      case string.starts_with(path, "/") && !string.contains(path, "\u{0000}") {
        True -> Some(Config(path, Server(url, token)))
        False -> None
      }
    }
    None
    | Some(settings.Slack(..))
    | Some(settings.Telegram(..))
    | Some(settings.Discord(..))
    | Some(settings.Teams(..))
    | Some(settings.WhatsApp(..)) -> None
  }
}

pub type Command {
  Join
  Stop
}

pub fn command(text: String) -> Option(Command) {
  case text |> string.trim |> string.lowercase {
    "join call" -> Some(Join)
    "stop call" -> Some(Stop)
    _ -> None
  }
}

pub type Message {
  Written(
    bot: Mattermost,
    mention: Mention,
    person: Recipient,
    command: Command,
  )
  Started(channel: String, pid: Pid, control: Subject(room.Control))
  Ended(pid: Pid)
  ParentEnded
}

type Worker {
  Worker(pid: Pid, control: Option(Subject(room.Control)))
}

pub fn start(
  context: Context,
  settings: Config,
) -> actor.StartResult(Subject(Message)) {
  let parent = process.self()
  actor.new_with_initialiser(1000, fn(subject) {
    process.trap_exits(True)
    let selector =
      process.new_selector()
      |> process.select(subject)
      |> process.select_trapped_exits(fn(exit) {
        case exit.pid == parent {
          True -> ParentEnded
          False -> Ended(exit.pid)
        }
      })
    actor.initialised(#(subject, dict.new()))
    |> actor.selecting(selector)
    |> actor.returning(subject)
    |> Ok
  })
  |> actor.on_message(fn(state, event) {
    let #(subject, workers) = state
    case event {
      Written(bot, mention, person, Join) -> {
        let workers =
          join(context, settings, subject, workers, bot, mention, person)
        actor.continue(#(subject, workers))
      }
      Written(bot, mention, _, Stop) -> {
        case dict.get(workers, mention.room) {
          Ok(Worker(control: Some(control), ..)) ->
            process.send(control, room.Stop(mention.sender))
          Ok(Worker(control: None, ..)) | Error(Nil) ->
            tell(bot, mention.room, "I am not connected to this call.")
        }
        actor.continue(state)
      }
      Started(channel, pid, control) -> {
        let workers = case dict.get(workers, channel) {
          Ok(Worker(pid: current, ..)) if current == pid ->
            dict.insert(workers, channel, Worker(pid, Some(control)))
          Ok(Worker(..)) | Error(Nil) -> workers
        }
        actor.continue(#(subject, workers))
      }
      Ended(pid) ->
        actor.continue(#(
          subject,
          dict.filter(workers, fn(_, worker) { worker.pid != pid }),
        ))
      ParentEnded -> actor.stop()
    }
  })
  |> actor.start
}

pub fn accept(
  manager: Option(Subject(Message)),
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
) -> Option(fn() -> Nil) {
  use command <- option.map(command(mention.request))
  fn() {
    case manager {
      Some(manager) ->
        process.send(manager, Written(bot, mention, person, command))
      None -> tell(bot, mention.address, "Live call voice is not configured.")
    }
  }
}

fn join(
  context: Context,
  settings: Config,
  subject: Subject(Message),
  workers: Dict(String, Worker),
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
) -> Dict(String, Worker) {
  use <- bool.lazy_guard(
    dict.has_key(workers, mention.room) || dict.size(workers) >= 4,
    fn() {
      tell(
        bot,
        mention.address,
        "I am already joining a call in this channel or am at my call limit.",
      )
      workers
    },
  )
  // A delayed ineligible post must not reserve this channel ahead of a join
  // written during the call.
  case admit(context, settings, bot, mention, person) {
    Error(_) -> {
      refuse(context, bot, mention, person)
      workers
    }
    Ok(call) -> {
      let owner = process.self()
      let pid =
        process.spawn(fn() {
          let control = process.new_subject()
          process.send(subject, Started(mention.room, process.self(), control))
          let joined = {
            use Nil <- result.try(disclose(context, bot, mention, person))
            room.run(context, bot, call, settings.path, control, owner)
          }
          case joined {
            Ok(_) ->
              log(context, person, "mattermost.call.leave", audit.Allowed)
            Error(_) -> refuse(context, bot, mention, person)
          }
        })
      dict.insert(workers, mention.room, Worker(pid, None))
    }
  }
}

fn admit(
  context: Context,
  settings: Config,
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
) -> Result(Call, exchange.Refused) {
  let configured =
    context.media.transcriber != None && context.media.speaker != None
  use <- bool.guard(!configured, Error(Refused))
  use sharing <- result.try(exchange.shared(context, mention.room))
  use bot_id <- result.try(
    api.bot_id(settings.server) |> result.replace_error(Refused),
  )
  use roster <- result.try(
    api.roster(settings.server, mention.room, bot_id)
    |> result.replace_error(Refused),
  )
  let permitted =
    mention.written_ms >= sharing.since_ms
    && mention.written_ms >= roster.start_ms
    && list.contains(roster.members, mention.sender)
    && shared_intake.may_start(context, person.id) == Ok(True)
    && mattermost.person_of(bot.store, mention.sender) == Ok(Some(person.id))
  use <- bool.guard(
    !policy.can_start(
      configured,
      permitted,
      mention.sender,
      roster.participants,
    ),
    Error(Refused),
  )
  use <- bool.guard(
    list.any(roster.participants, fn(member) { member.user == bot_id }),
    Error(Refused),
  )
  Ok(Call(
    settings.server,
    mention.room,
    bot_id,
    roster.call,
    mention.sender,
    "call-" <> roster.call <> "-" <> mention.id,
  ))
}

fn disclose(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
) -> Result(Nil, exchange.Refused) {
  use _ <- result.try(
    context.record(record.action(
      audit.Person(person.id),
      None,
      "mattermost.call.request",
      "mattermost",
      audit.Allowed,
    ))
    |> result.replace_error(Refused),
  )
  bot.api.send(
    mention.room,
    "Kumonren is about to join this call. While connected, it transcribes speech from linked participants as shared requests and speaks final answers to everyone in the call. Transcripts are kept in Kumonren; audio is not saved. Mute or leave to avoid transcription. Type `@"
      <> bot_name(context)
      <> " stop call` in this channel to stop voice.",
    [],
  )
  |> result.replace_error(Refused)
}

fn refuse(
  context: Context,
  bot: Mattermost,
  mention: Mention,
  person: Recipient,
) -> Nil {
  log(context, person, "mattermost.call.join", audit.Denied)
  tell(bot, mention.address, "I could not join the active call.")
}

fn bot_name(context: Context) -> String {
  case context.rooms {
    Some(rooms) -> rooms.name() |> result.unwrap("bot")
    None -> "bot"
  }
}

fn log(
  context: Context,
  person: Recipient,
  action: String,
  outcome: audit.Outcome,
) -> Nil {
  record.keep(
    context,
    record.action(audit.Person(person.id), None, action, "mattermost", outcome),
  )
}

fn tell(bot: Mattermost, address: String, text: String) -> Nil {
  let _ = bot.api.send(address, text, [])
  Nil
}
