//// Watching a turn until it ends or waits for the person. The stream of events
//// gives the reply as it comes. The state is read from the conversation, so
//// nothing depends on when a part of the stream arrives.

import cli/api
import cli/command.{type Output, type Place}
import cli/conversation.{type Message, type Turn}
import cli/events.{type Event}
import cli/exit
import cli/hub.{type Hub}
import cli/view
import ffi
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Which turn to watch.
pub type Target {
  /// The one that answers the message with this number.
  AnswerTo(sequence: Int)
  /// The one of the latest message.
  Latest
}

type Signal {
  Arrived(Event)
  Ended
}

type Watch {
  Watch(
    hub: Hub,
    place: Place,
    target: Target,
    output: Output,
    turn: Option(String),
    stream: Option(Subject(Signal)),
    /// The number of the last event that was seen.
    after: Int,
    /// The model request whose reply is on the screen, and that reply so far.
    request: Option(String),
    shown: String,
  )
}

/// How long one answer of the hub stays open before the client asks again.
const stream_ms = 600_000

const look_every_ms = 2000

/// Times that the client asks again when the hub is busy or away.
const patience = 30

pub fn turn(
  hub: Hub,
  place: Place,
  target: Target,
  output: Output,
) -> Result(exit.Code, hub.Failure) {
  Watch(hub, place, target, output, None, None, 0, None, "")
  |> look
}

fn look(watch: Watch) -> Result(exit.Code, hub.Failure) {
  use #(body, messages) <- result.try(read(watch.hub, watch.place, patience))
  case found(messages, watch.target) {
    None if messages == [] -> {
      io.println_error("There is no message to follow.")
      Ok(exit.Refused)
    }
    None -> {
      process.sleep(500)
      look(watch)
    }
    Some(turn) -> act(of(watch, turn), body, turn)
  }
}

fn found(messages: List(Message), target: Target) -> Option(Turn) {
  case target {
    AnswerTo(sequence) -> conversation.turn_of(messages, sequence)
    Latest ->
      case list.last(messages) {
        Ok(message) -> conversation.turn_of(messages, message.sequence)
        Error(Nil) -> None
      }
  }
}

/// A new turn starts from its first event.
fn of(watch: Watch, turn: Turn) -> Watch {
  case watch.turn == Some(turn.id) {
    True -> watch
    False ->
      Watch(
        ..watch,
        turn: Some(turn.id),
        stream: None,
        after: 0,
        request: None,
        shown: "",
      )
  }
}

fn act(
  watch: Watch,
  body: String,
  turn: Turn,
) -> Result(exit.Code, hub.Failure) {
  case turn.state {
    conversation.Done(answer) -> {
      let watch = drain(watch, 3000)
      finish(watch, body, rest(watch.shown, view.clean(answer)))
      Ok(exit.Success)
    }
    conversation.Failed(code) -> {
      let watch = drain(watch, 500)
      finish(watch, body, "")
      io.println_error("The turn failed: " <> view.clean(code))
      Ok(exit.TurnFailed)
    }
    conversation.Stopped -> {
      let watch = drain(watch, 500)
      finish(watch, body, "")
      io.println_error("The turn was stopped.")
      Ok(exit.TurnStopped)
    }
    conversation.Waiting(Some(card), _) -> {
      finish(drain(watch, 500), body, "")
      io.println_error(view.card(card, watch.place))
      Ok(exit.Waiting)
    }
    conversation.Waiting(None, Some(question)) -> {
      finish(drain(watch, 500), body, "")
      io.println_error(view.question(question, watch.place))
      Ok(exit.Waiting)
    }
    conversation.Running
    | conversation.Stopping
    | conversation.Waiting(None, None) ->
      watch |> open |> listen(look_every_ms) |> look
  }
}

/// What the person has not seen of the answer.
fn rest(shown: String, answer: String) -> String {
  case shown {
    "" -> answer
    _ ->
      case string.starts_with(answer, shown) {
        True -> string.drop_start(answer, string.length(shown))
        False -> "\n" <> answer
      }
  }
}

fn finish(watch: Watch, body: String, more: String) -> Nil {
  case watch.output {
    command.Json -> io.println(body)
    command.Text ->
      case watch.shown <> more {
        "" -> Nil
        _ -> io.println(more)
      }
  }
}

fn read(
  hub: Hub,
  place: Place,
  tries: Int,
) -> Result(#(String, List(Message)), hub.Failure) {
  case hub.call(hub, api.Read(place), "", []) {
    Ok(body) ->
      hub.read(body, conversation.decoder(), "a conversation")
      |> result.map(fn(messages) { #(body, messages) })
    Error(failure) ->
      case tries > 0 && hub.is_passing(failure) {
        True -> {
          process.sleep(look_every_ms)
          read(hub, place, tries - 1)
        }
        False -> Error(failure)
      }
  }
}

fn open(watch: Watch) -> Watch {
  case watch.stream, watch.turn {
    None, Some(turn) -> {
      let signals = process.new_subject()
      let url = watch.hub.url <> api.path(api.Events(turn))
      let headers = case watch.after {
        0 -> hub.headers(watch.hub.auth)
        after -> [
          #("last-event-id", int.to_string(after)),
          ..hub.headers(watch.hub.auth)
        ]
      }
      process.spawn_unlinked(fn() { stream(url, headers, signals) })
      Watch(..watch, stream: Some(signals))
    }
    Some(_), _ | None, None -> watch
  }
}

fn stream(
  url: String,
  headers: List(#(String, String)),
  signals: Subject(Signal),
) -> Nil {
  // A broken or refused stream shows in the next look at the conversation.
  let _ =
    ffi.http_get_stream(
      url:,
      headers:,
      timeout_ms: stream_ms,
      from: <<>>,
      with: fn(kept, _, bytes) {
        let #(arrived, rest) = events.split(<<kept:bits, bytes:bits>>)
        list.each(arrived, fn(event) { process.send(signals, Arrived(event)) })
        rest
      },
    )
  process.send(signals, Ended)
}

/// Shows what arrives, until something happens that changes the turn, or the
/// time is up.
fn listen(watch: Watch, wait_ms: Int) -> Watch {
  case watch.stream {
    None -> {
      process.sleep(wait_ms)
      watch
    }
    Some(signals) ->
      case process.receive(signals, wait_ms) {
        Error(Nil) -> watch
        Ok(Ended) -> {
          process.sleep(look_every_ms)
          Watch(..watch, stream: None)
        }
        Ok(Arrived(event)) -> {
          let watch = show(watch, event)
          case changes_turn(event.kind) {
            True -> watch
            False -> listen(watch, wait_ms)
          }
        }
      }
  }
}

/// Takes the events that still come, for at most `wait_ms` between two.
fn drain(watch: Watch, wait_ms: Int) -> Watch {
  case watch.stream {
    None -> watch
    Some(signals) ->
      case process.receive(signals, wait_ms) {
        Error(Nil) -> watch
        Ok(Ended) -> Watch(..watch, stream: None)
        Ok(Arrived(event)) -> drain(show(watch, event), wait_ms)
      }
  }
}

fn changes_turn(kind: String) -> Bool {
  case kind {
    "approval.requested"
    | "question.asked"
    | "turn.done"
    | "turn.failed"
    | "turn.stopped" -> True
    _ -> False
  }
}

fn show(watch: Watch, event: Event) -> Watch {
  let watch = Watch(..watch, after: event.sequence)
  case watch.output {
    command.Json -> {
      io.println(event.data)
      watch
    }
    command.Text ->
      case event.text {
        None -> watch
        Some(text) -> {
          let text = view.clean(text)
          let before = case watch.request == event.request {
            True -> watch.shown
            False -> {
              case watch.shown {
                "" -> Nil
                _ -> io.print("\n")
              }
              ""
            }
          }
          io.print(text)
          Watch(..watch, request: event.request, shown: before <> text)
        }
      }
  }
}
