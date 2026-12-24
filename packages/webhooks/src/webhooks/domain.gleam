//// What a program hears about a turn: its id and its state, never its text.
//// Pure.

import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string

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

pub fn state_name(state: State) -> String {
  case state {
    Done -> "done"
    Failed -> "failed"
    Stopped -> "stopped"
    WaitsForPerson -> "waiting"
  }
}

pub fn read_state(name: String) -> Result(State, Nil) {
  list.find(states, fn(state) { state_name(state) == name })
}

/// The name of the event for programs.
pub fn event_type(state: State) -> String {
  "turn." <> state_name(state)
}

/// The id of a message, the same at every try, so the program can tell a repeat.
pub fn id(key_id: String, number: Int) -> String {
  key_id <> "-" <> int.to_string(number)
}

/// The key and the number in such an id.
pub fn read_id(id: String) -> Result(#(String, Int), Nil) {
  case string.split(id, "-") {
    [key_id, number] ->
      int.parse(number) |> result.map(fn(number) { #(key_id, number) })
    _ -> Error(Nil)
  }
}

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
