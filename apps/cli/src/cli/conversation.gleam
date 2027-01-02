//// A conversation as the API returns it, read as far as the client needs.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}

pub type Card {
  Card(
    id: String,
    tool: String,
    arguments: String,
    digest: String,
    expires_at: String,
    earlier_outcome_unknown: Bool,
    /// Who may answer, when this person may not.
    waits_for: List(String),
  )
}

pub type Question {
  Question(
    id: String,
    text: String,
    options: List(String),
    default: String,
    expires_at: String,
  )
}

pub type State {
  Running
  Stopping
  Stopped
  /// Without a card and a question the plan of the turn looks again by itself.
  Waiting(card: Option(Card), question: Option(Question))
  Done(answer: String)
  Failed(code: String)
}

/// `steps` is how many there are.
pub type Turn {
  Turn(id: String, state: State, steps: Int)
}

/// Steps of a turn: the number of each and, for the call of a tool, its name. A
/// call comes again when it has its result.
pub type Steps {
  Steps(calls: List(#(Int, Option(String))), next: String, more: Bool)
}

pub type Message {
  Message(
    sequence: Int,
    text: String,
    cancelled: Bool,
    /// `Some` for a correction of a running turn: whether that turn read it.
    correction_read: Option(Bool),
    turn: Option(Turn),
  )
}

/// A conversation as the list of them names it.
pub type Listed {
  Listed(
    name: String,
    team: Option(String),
    title: String,
    last_message_at: String,
  )
}

/// A page of the list, and the cursor of the page after it.
pub fn list_decoder() -> Decoder(#(List(Listed), Option(String))) {
  let listed = {
    use name <- decode.field("name", decode.string)
    use team <- decode.field("team", decode.optional(decode.string))
    use title <- decode.field("title", decode.string)
    use at <- decode.field("last_message_at", decode.string)
    decode.success(Listed(name, team, title, at))
  }
  use found <- decode.field("sessions", decode.list(listed))
  use next <- decode.field("next_cursor", decode.optional(decode.string))
  decode.success(#(found, next))
}

pub fn decoder() -> Decoder(List(Message)) {
  decode.at(["messages"], decode.list(shown()))
  |> decode.map(option.values)
}

/// A cancelled message will never have a turn.
pub type Answer {
  Pending
  Cancelled
  AnsweredBy(Turn)
}

pub fn turn_of(messages: List(Message), sequence: Int) -> Answer {
  find_turn(messages, sequence, None)
}

fn find_turn(
  messages: List(Message),
  sequence: Int,
  previous: Option(Turn),
) -> Answer {
  case messages {
    [] -> Pending
    [message, ..rest] if message.sequence != sequence ->
      find_turn(rest, sequence, option.or(message.turn, previous))
    [Message(cancelled: True, ..), ..] -> Cancelled
    [Message(turn: Some(turn), ..), ..] -> AnsweredBy(turn)
    [Message(correction_read: Some(read), ..), ..] ->
      case previous {
        Some(turn) ->
          case read || is_active(turn.state) {
            True -> AnsweredBy(turn)
            False -> Pending
          }
        None -> Pending
      }
    [Message(correction_read: None, ..), ..] -> Pending
  }
}

pub fn latest_turn(messages: List(Message)) -> Option(Turn) {
  list.fold(messages, None, fn(found, message) {
    option.or(message.turn, found)
  })
}

/// The turns that can still be stopped.
pub fn active_turns(messages: List(Message)) -> List(String) {
  list.filter_map(messages, fn(message) {
    case message.turn {
      Some(turn) ->
        case is_active(turn.state) {
          True -> Ok(turn.id)
          False -> Error(Nil)
        }
      None -> Error(Nil)
    }
  })
  |> list.unique
}

/// The message of the first turn that runs or waits.
pub fn first_active(messages: List(Message)) -> Option(Int) {
  list.find_map(messages, fn(message) {
    case message.turn {
      Some(turn) ->
        case is_active(turn.state) {
          True -> Ok(message.sequence)
          False -> Error(Nil)
        }
      None -> Error(Nil)
    }
  })
  |> option.from_result
}

/// Whether the turn can still be stopped.
pub fn is_active(state: State) -> Bool {
  case state {
    Running | Stopping | Waiting(..) -> True
    Stopped | Done(..) | Failed(..) -> False
  }
}

/// None for a message that its person took back.
fn shown() -> Decoder(Option(Message)) {
  use undone <- decode.optional_field("undone", False, decode.bool)
  use message <- decode.map(message())
  case undone {
    True -> None
    False -> Some(message)
  }
}

fn message() -> Decoder(Message) {
  use sequence <- decode.field("sequence", decode.int)
  use text <- decode.field("text", decode.string)
  use cancelled <- decode.field("cancelled", decode.bool)
  use correction_read <- decode.field(
    "correction_read",
    decode.optional(decode.bool),
  )
  use turn <- decode.field("turn", decode.optional(turn()))
  decode.success(Message(sequence:, text:, cancelled:, correction_read:, turn:))
}

fn turn() -> Decoder(Turn) {
  use id <- decode.field("turn_id", decode.string)
  use steps <- decode.optional_field("step_count", 0, decode.int)
  use state <- decode.then(state())
  decode.success(Turn(id, state, steps))
}

pub fn steps_decoder() -> Decoder(Steps) {
  let step = {
    use number <- decode.field("number", decode.int)
    use kind <- decode.field("kind", decode.string)
    case kind {
      "tool_call" -> {
        use name <- decode.field("name", decode.string)
        decode.success(#(number, Some(name)))
      }
      _ -> decode.success(#(number, None))
    }
  }
  use calls <- decode.field("steps", decode.list(step))
  use next <- decode.field("next", decode.string)
  use more <- decode.field("more", decode.bool)
  decode.success(Steps(calls:, next:, more:))
}

fn state() -> Decoder(State) {
  use name <- decode.field("state", decode.string)
  case name {
    "running" -> decode.success(Running)
    "stopping" -> decode.success(Stopping)
    "stopped" -> decode.success(Stopped)
    "waiting" -> {
      use card <- decode.optional_field(
        "approval",
        None,
        decode.map(card(), Some),
      )
      use question <- decode.optional_field(
        "question",
        None,
        decode.map(question(), Some),
      )
      decode.success(Waiting(card, question))
    }
    "done" ->
      decode.at(["answer"], decode.string)
      |> decode.map(fn(answer) { Done(readable(answer)) })
    "failed" -> decode.at(["code"], decode.string) |> decode.map(Failed)
    _ -> decode.failure(Running, "a state of a turn")
  }
}

/// The answer of the personal agent is a text in a JSON object of its own, as
/// the event stream does not have it. An answer of another shape stays as it is.
fn readable(answer: String) -> String {
  case json.parse(answer, decode.dict(decode.string, decode.dynamic)) {
    Ok(fields) ->
      case dict.to_list(fields) {
        [#("text", value)] ->
          case decode.run(value, decode.string) {
            Ok(text) -> text
            Error(_) -> answer
          }
        _ -> answer
      }
    Error(_) -> answer
  }
}

fn card() -> Decoder(Card) {
  use id <- decode.field("id", decode.string)
  use tool <- decode.field("tool", decode.string)
  use arguments <- decode.field("arguments", decode.string)
  use digest <- decode.field("action_digest", decode.string)
  use expires_at <- decode.field("expires_at", decode.string)
  use unknown <- decode.field("earlier_outcome_unknown", decode.bool)
  use waits_for <- decode.optional_field(
    "waits_for",
    [],
    decode.list(decode.string),
  )
  decode.success(Card(
    id:,
    tool:,
    arguments:,
    digest:,
    expires_at:,
    earlier_outcome_unknown: unknown,
    waits_for:,
  ))
}

fn question() -> Decoder(Question) {
  use id <- decode.field("id", decode.string)
  use text <- decode.field("text", decode.string)
  use options <- decode.field("options", decode.list(decode.string))
  use default <- decode.field("default", decode.string)
  use expires_at <- decode.field("expires_at", decode.string)
  decode.success(Question(id:, text:, options:, default:, expires_at:))
}
