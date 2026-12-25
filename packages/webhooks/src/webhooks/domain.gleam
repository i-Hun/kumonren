//// What a program hears about a turn: its id and its state, never its text.
//// Pure.

import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import gleam/string

/// What has become of a turn.
pub type State {
  Done
  Failed
  Stopped
  WaitsForPerson
}

/// A notice of a key. `conversation` is the name that the program gave it, and
/// `created_at` is RFC 3339 in UTC.
pub type Notice {
  Notice(
    key_id: String,
    number: Int,
    turn_id: String,
    conversation: String,
    state: State,
    created_at: String,
  )
}

const states = [Done, Failed, Stopped, WaitsForPerson]

/// The name in the database.
pub fn state_name(state: State) -> String {
  case state {
    Done -> "done"
    Failed -> "failed"
    Stopped -> "stopped"
    WaitsForPerson -> "waiting"
  }
}

/// The state with this name, if it is one.
pub fn read_state(name: String) -> Option(State) {
  list.find(states, fn(state) { state_name(state) == name })
  |> option.from_result
}

/// The name of the event for programs.
pub fn event_type(state: State) -> String {
  "turn." <> state_name(state)
}

/// The id of a message, the same at every try, so the program can tell a repeat.
pub fn id(key_id: String, number: Int) -> String {
  key_id <> "-" <> int.to_string(number)
}

/// The key and the number in such an id, if it is one.
pub fn read_id(id: String) -> Option(#(String, Int)) {
  case string.split(id, "-") {
    [key_id, number] ->
      int.parse(number)
      |> option.from_result
      |> option.map(fn(number) { #(key_id, number) })
    _ -> None
  }
}

/// The message, in JSON.
pub fn body(notice: Notice) -> String {
  json.object([
    #("type", json.string(event_type(notice.state))),
    #("timestamp", json.string(notice.created_at)),
    #(
      "data",
      json.object([
        #("key_id", json.string(notice.key_id)),
        #("number", json.int(notice.number)),
        #("conversation", json.string(notice.conversation)),
        #("turn_id", json.string(notice.turn_id)),
      ]),
    ),
  ])
  |> json.to_string
}
