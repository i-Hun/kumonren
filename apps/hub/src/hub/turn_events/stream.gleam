//// The server-sent event stream of one turn. A reader holds only its position:
//// every page comes from the journal, never from memory, so a restart of the
//// hub loses nothing and a slow or gone client holds no database connection.

import audit
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/list
import gleam/otp/actor
import gleam/string
import gleam/string_tree
import gleam/time/calendar
import gleam/time/timestamp
import mist
import wisp

/// How long a reader waits before it asks the journal for new events, and how
/// soon a dropped client is asked to reconnect.
pub const poll_milliseconds = 1000

pub const reconnect_milliseconds = 2000

type Message {
  Tick
}

type State {
  State(subject: Subject(Message), after: Int)
}

type Sending {
  Sent
  Gone
}

/// Opens the stream after a position in the journal. Events already stored
/// come out page by page; the final event closes the stream.
pub fn open(
  request: Request(mist.Connection),
  journal: audit.Journal,
  turn_id: String,
  after: Int,
) -> Response(mist.ResponseData) {
  mist.server_sent_events(
    request,
    response.new(200) |> response.set_header("x-accel-buffering", "no"),
    fn(subject) {
      process.send(subject, Tick)
      State(subject, after)
    },
    loop_with(journal, turn_id),
  )
}

fn loop_with(
  journal: audit.Journal,
  turn_id: String,
) -> fn(State, Message, mist.SSEConnection) -> actor.Next(State, Message) {
  fn(state: State, _message: Message, conn: mist.SSEConnection) {
    case audit.events_after(journal, turn_id:, after: state.after) {
      Ok(audit.Page(events:, next:)) ->
        case send_all(conn, events) {
          Gone -> actor.stop()
          Sent -> {
            let reached = case list.last(events) {
              Ok(recorded) -> recorded.sequence
              Error(Nil) -> state.after
            }
            case next {
              audit.ReadOn(_) -> next_tick(state, reached, 0)
              audit.Wait(_) -> next_tick(state, reached, poll_milliseconds)
              audit.Ended -> actor.stop()
            }
          }
        }
      Error(audit.TryAgain) -> next_tick(state, state.after, poll_milliseconds)
      Error(audit.UnknownTurn) -> {
        wisp.log_error("turn_events: the turn is gone")
        actor.stop()
      }
      Error(audit.UnknownSequence) -> {
        wisp.log_error("turn_events: the journal lost the position")
        actor.stop()
      }
      Error(audit.Failed(detail:)) -> {
        wisp.log_error("audit: " <> detail)
        actor.stop()
      }
    }
  }
}

fn next_tick(
  state: State,
  after: Int,
  delay: Int,
) -> actor.Next(State, Message) {
  let _ = process.send_after(state.subject, delay, Tick)
  actor.continue(State(state.subject, after))
}

fn send_all(conn: mist.SSEConnection, events: List(audit.Recorded)) -> Sending {
  case events {
    [] -> Sent
    [recorded, ..rest] ->
      case mist.send_event(conn, frame(recorded)) {
        Ok(_) -> send_all(conn, rest)
        Error(_) -> Gone
      }
  }
}

/// One event as SSE: its number for `Last-Event-ID`, the event as JSON.
pub fn frame(recorded: audit.Recorded) -> mist.SSEEvent {
  mist.event(string_tree.from_string(payload(recorded)))
  |> mist.event_id(int.to_string(recorded.sequence))
  |> mist.event_retry(reconnect_milliseconds)
}

/// The data of one event: the number, its kind, its facts and the time.
pub fn payload(recorded: audit.Recorded) -> String {
  let audit.Recorded(
    sequence:,
    event: audit.Event(turn_id:, kind:, facts:),
    created_at:,
  ) = recorded
  json.object([
    #("sequence", json.int(sequence)),
    #("turn_id", json.string(turn_id)),
    #("kind", json.string(kind)),
    #("facts", facts_json(facts)),
    #(
      "created_at",
      json.string(timestamp.to_rfc3339(created_at, calendar.utc_offset)),
    ),
  ])
  |> json.to_string
}

fn facts_json(facts: dict.Dict(String, audit.Fact)) -> json.Json {
  facts
  |> dict.to_list
  |> list.sort(fn(left, right) { string.compare(left.0, right.0) })
  |> list.map(fn(pair) { #(pair.0, fact_json(pair.1)) })
  |> json.object
}

fn fact_json(fact: audit.Fact) -> json.Json {
  case fact {
    audit.Number(value) -> json.int(value)
    audit.Code(value) -> json.string(value)
  }
}
