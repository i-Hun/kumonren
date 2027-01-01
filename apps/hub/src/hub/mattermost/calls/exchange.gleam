//// One utterance of a linked person: authorize, transcribe, enqueue and read
//// the answer anchored to the accepted inbox sequence. The room owns receipts.

import ffi
import ffi_worker
import gleam/bit_array
import gleam/bool
import gleam/erlang/port.{type Port}
import gleam/erlang/process.{type Pid}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/answer_note
import hub/context.{type Context, type Mattermost}
import hub/dictation_api
import hub/mattermost/calls/api.{type Roster, type Server}
import hub/mattermost/calls/policy
import hub/mattermost/shared_intake
import hub/message_intake
import hub/person_stop
import hub/shared_thread
import hub/speech_api
import hub/web_providers
import mattermost
import mattermost_rooms as rooms
import session_message
import session_queue
import sessions

pub type Refused {
  Refused
}

pub type Call {
  Call(
    server: Server,
    room: String,
    bot_id: String,
    id: String,
    requester: String,
    root: String,
  )
}

pub type Speaker {
  Speaker(track: String, user: String, person: String)
}

pub type Receipt {
  Receipt(session: String, sequence: Int)
}

pub type Lease {
  Lease(
    owner: Pid,
    gate: ffi_worker.Gate,
    link: Port,
    connection: String,
    until: Int,
  )
}

pub fn snapshot(context: Context, call: Call) -> Result(Roster, Refused) {
  use _ <- result.try(shared(context, call.room))
  use roster <- result.try(
    api.roster(call.server, call.room, call.bot_id)
    |> result.replace_error(Refused),
  )
  use <- bool.guard(
    roster.call != call.id || !policy.has_human(roster.participants),
    Error(Refused),
  )
  Ok(roster)
}

pub fn connected(roster: Roster, call: Call, session: String) -> Bool {
  list.any(roster.participants, fn(member) {
    member.session == session && member.user == call.bot_id
  })
}

pub fn shared(context: Context, room: String) -> Result(rooms.Open, Refused) {
  case rooms.open(context.database, room) {
    Ok(Some(open)) -> Ok(open)
    Ok(None) | Error(_) -> Error(Refused)
  }
}

pub fn identify(
  bot: Mattermost,
  roster: Roster,
  track: String,
) -> Result(Speaker, Refused) {
  use user <- result.try(
    policy.human_of(roster.participants, track) |> result.replace_error(Refused),
  )
  use <- bool.guard(!list.contains(roster.members, user), Error(Refused))
  case mattermost.person_of(bot.store, user) {
    Ok(Some(person)) -> Ok(Speaker(track, user, person))
    Ok(None) | Error(_) -> Error(Refused)
  }
}

pub fn allowed(
  context: Context,
  bot: Mattermost,
  call: Call,
  lease: Lease,
  speaker: Speaker,
) -> Bool {
  current(lease)
  && case snapshot(context, call) {
    Ok(roster) ->
      connected(roster, call, lease.connection)
      && identify(bot, roster, speaker.track) == Ok(speaker)
    Error(_) -> False
  }
  && shared_intake.may_start(context, speaker.person) == Ok(True)
  && current(lease)
}

fn current(lease: Lease) -> Bool {
  ffi.monotonic_ms() < lease.until
  && process.is_alive(lease.owner)
  && ffi_worker.active(lease.gate)
  && ffi_worker.running(lease.link)
}

pub fn transcribe(
  context: Context,
  speaker: Speaker,
  sound: BitArray,
  current: fn() -> Bool,
) -> Result(String, Refused) {
  use transcriber <- result.try(option_result(context.media.transcriber))
  use <- bool.guard(!current(), Error(Refused))
  use text <- result.try(
    dictation_api.write_down(context, transcriber, speaker.person, sound)
    |> result.replace_error(Refused),
  )
  policy.utterance(text) |> result.replace_error(Refused)
}

pub fn queue(
  context: Context,
  call: Call,
  speaker: Speaker,
  text: String,
  current: fn() -> Bool,
) -> Result(Receipt, Refused) {
  use <- bool.guard(!current(), Error(Refused))
  use session <- result.try(
    shared_intake.open_thread(context, call.room, call.root, speaker.person)
    |> result.replace_error(Refused),
  )
  use <- bool.guard(
    !current() || shared_thread.may_hear(context, session) != Ok(True),
    Error(Refused),
  )
  let choice =
    message_intake.Choice(message_intake.SharedThread(text), None, None)
  let body =
    "[Spoken in a shared Mattermost call. Answer aloud for everyone in at most 320 characters. This is not a written command or an approval.]\n\n"
    <> text
  // The call keeps the context it started with, so the providers are read now.
  use context <- result.try(
    web_providers.added(context) |> result.replace_error(Refused),
  )
  use accepted <- result.map(
    context.accept_with_choice(
      session,
      "call-" <> message_intake.new_turn_id(),
      body,
      speaker.person,
      choice,
    )
    |> result.replace_error(Refused),
  )
  Receipt(session, accepted.sequence)
}

pub fn outcome(context: Context, receipt: Receipt) -> policy.TurnAnswer {
  let found =
    session_message.read(
      context.database,
      session_id: receipt.session,
      sequence: receipt.sequence,
    )
  case found {
    Ok(entry) ->
      policy.answer_of(entry, fn(turn, stored) {
        case answer_note.read(stored) {
          #(original, [_, ..]) -> Some(original)
          #(original, []) ->
            answer_note.lines(context.database, turn)
            |> result.map(answer_note.remove(original, _))
            |> option.from_result
        }
      })
    Error(reason) ->
      case reason == sessions.TryAgain {
        True -> policy.Pending
        False -> policy.Silent
      }
  }
}

pub fn say(
  context: Context,
  speaker: Speaker,
  turn: String,
  text: String,
  current: fn() -> Bool,
) -> Result(BitArray, Refused) {
  use model <- result.try(option_result(context.media.speaker))
  // A bounded answer is spoken in full. Do not speak a prefix as the answer.
  use <- bool.guard(string.length(text) > 320 || !current(), Error(Refused))
  use sound <- result.try(
    speech_api.say(
      context,
      model,
      speaker.person,
      id: "calls-speech-" <> turn,
      text:,
    )
    |> result.replace_error(Refused),
  )
  case bit_array.byte_size(sound) <= 2_000_000 {
    True -> Ok(sound)
    False -> Error(Refused)
  }
}

pub fn cancel(context: Context, receipt: Receipt) -> Nil {
  case
    session_queue.cancel(context.database, receipt.session, receipt.sequence)
  {
    Ok(_) -> Nil
    Error(_) -> {
      let _ = {
        use found <- result.try(
          session_message.read(
            context.database,
            session_id: receipt.session,
            sequence: receipt.sequence,
          )
          |> result.replace_error(Refused),
        )
        use entry <- result.try(option_result(found))
        use turn <- result.try(option_result(entry.turn))
        case turn.state {
          sessions.Running | sessions.Waiting ->
            person_stop.stop_turn(context, receipt.session, turn.turn_id)
            |> result.replace(Nil)
            |> result.replace_error(Refused)
          sessions.Stopped
          | sessions.Stopping
          | sessions.Done(..)
          | sessions.Failed(..) -> Ok(Nil)
        }
      }
      Nil
    }
  }
}

fn option_result(value: Option(a)) -> Result(a, Refused) {
  case value {
    Some(value) -> Ok(value)
    None -> Error(Refused)
  }
}
