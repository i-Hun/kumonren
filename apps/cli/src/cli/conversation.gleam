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

pub type Turn {
  Turn(id: String, state: State)
}

pub type Message {
  Message(
    sequence: Int,
    text: String,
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
  decode.at(["messages"], decode.list(message()))
}

/// The turn that answers the message with this number. `None`: none yet.
pub fn turn_of(messages: List(Message), sequence: Int) -> Option(Turn) {
  let #(earlier, rest) =
    list.split_while(messages, fn(message) { message.sequence != sequence })
  case rest {
    [] -> None
    [Message(turn: Some(turn), ..), ..] -> Some(turn)
    [Message(correction_read: Some(read), ..), ..] ->
      case latest_turn(earlier) {
        Some(turn) if read -> Some(turn)
        Some(turn) ->
          case is_active(turn.state) {
            True -> Some(turn)
            False -> None
          }
        None -> None
      }
    [Message(correction_read: None, ..), ..] -> None
  }
}

pub fn latest_turn(messages: List(Message)) -> Option(Turn) {
  list.fold(messages, None, fn(found, message) {
    option.or(message.turn, found)
  })
}

/// Whether the turn can still be stopped.
pub fn is_active(state: State) -> Bool {
  case state {
    Running | Stopping | Waiting(..) -> True
    Stopped | Done(..) | Failed(..) -> False
  }
}

fn message() -> Decoder(Message) {
  use sequence <- decode.field("sequence", decode.int)
  use text <- decode.field("text", decode.string)
  use correction_read <- decode.field(
    "correction_read",
    decode.optional(decode.bool),
  )
  use turn <- decode.field("turn", decode.optional(turn()))
  decode.success(Message(sequence:, text:, correction_read:, turn:))
}

fn turn() -> Decoder(Turn) {
  use id <- decode.field("turn_id", decode.string)
  use state <- decode.then(state())
  decode.success(Turn(id, state))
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
  decode.success(Card(
    id:,
    tool:,
    arguments:,
    digest:,
    expires_at:,
    earlier_outcome_unknown: unknown,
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
