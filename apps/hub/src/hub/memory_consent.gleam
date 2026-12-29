//// Whether something from outside has reached a conversation. After that a
//// person has to allow what their agent wants to remember.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/string
import history.{type Event, ModelReply, Said, ToolResult}

/// Begins the script of a trigger in the message of a run. What the script
/// prints reaches the model too.
pub const script_opening = "\n\nThe script of this trigger. "

/// Whether a message of the conversation brings something from outside with it:
/// an event of another program, or a script.
pub fn brings_outside(message: String) -> Bool {
  string.contains(message, history.outside_data_opening)
  || string.contains(message, script_opening)
}

/// The model calls the tool that searches by this name.
pub const recall_tool = "recall"

/// The model calls the tool that writes by this name.
pub const remember_tool = "remember"

/// The model calls the tool that keeps schedules by this name. The hub writes
/// its answers from what the person said or allowed.
pub const schedule_tool = "schedule"

/// The model calls the tool that records how much the agent decides by this
/// name. The hub writes its answers.
pub const mode_tool = "conversation_mode"

/// What `recall` answers when there is no record.
pub const nothing_found = "nothing found"

/// What `recall` answers when the search failed.
pub const unavailable = "memory cannot be searched now"

/// What `recall` answers to arguments that it cannot read.
pub const query_shape =
  "not done: the arguments must be an object with the string \"query\" alone, of 1 to 1000 characters"

/// Who a record of `recall` is from when it is of the person alone.
pub const own = "you"

/// `events` is the history of one turn. From outside is the result of any tool
/// but `remember` and a `recall` that gave nothing but own records or one of the
/// hub's own answers.
pub fn outside(events: List(Event)) -> Bool {
  let #(_, found) =
    list.fold(events, #(dict.new(), False), fn(state, event) {
      let #(calls, found) = state
      case event {
        Said(ModelReply(tool_calls:, ..)) -> #(
          list.fold(tool_calls, calls, fn(calls, call) {
            dict.insert(calls, call.id, call.name)
          }),
          found,
        )
        Said(ToolResult(call_id:, content:, ..)) -> #(
          calls,
          found || !harmless(calls, call_id, content),
        )
        // A note of the engine can carry project files.
        Said(history.User(text)) -> #(calls, found || brings_outside(text))
        Said(history.System(_))
        | history.Compacted(_)
        | history.CallStarted(_)
        | history.CallHeld(_) -> state
      }
    })
  found
}

fn harmless(
  calls: Dict(String, String),
  call_id: String,
  content: String,
) -> Bool {
  case dict.get(calls, call_id) {
    Ok(name)
      if name == remember_tool || name == schedule_tool || name == mode_tool
    -> True
    Ok(name) if name == recall_tool -> only_own(content)
    Ok(_) | Error(Nil) -> False
  }
}

/// What does not parse counts as from outside.
fn only_own(content: String) -> Bool {
  let from = decode.list(decode.at(["from"], decode.string))
  let own_words =
    content == nothing_found || content == unavailable || content == query_shape
  case own_words, json.parse(content, from) {
    True, _ -> True
    False, Ok(all) -> list.all(all, fn(one) { one == own })
    False, Error(_) -> False
  }
}
