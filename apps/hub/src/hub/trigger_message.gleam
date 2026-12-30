//// The text sent to a conversation by a trigger.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/memory_consent
import hub/run_delivery
import triggers.{type Waiting}

const message_limit = 32_000

pub fn make(waiting: Waiting) -> String {
  // A correction is not run first, so the agent has to see the script too.
  let script = case waiting.script {
    None -> ""
    Some(script) ->
      memory_consent.script_opening
      <> "It runs before you, and you are called only when it does not end with "
      <> "0:\n"
      <> script
  }
  let silence = case waiting.report == triggers.chat_if_news {
    True -> run_delivery.ask_for_silence
    False -> ""
  }
  case waiting.event {
    None ->
      waiting.prompt
      <> "\n\n(Started by the trigger \""
      <> waiting.name
      <> "\", planned for "
      <> waiting.planned_wall
      <> " "
      <> waiting.zone
      <> ".)"
      <> script
      <> silence
    Some(event) -> {
      let head =
        waiting.prompt
        <> script
        <> silence
        <> "\n\n(Started by the trigger \""
        <> waiting.name
        <> "\" on an event of another program."
      with_data(head, event)
    }
  }
}

/// Both a trigger event and a background command can bring outside data.
pub fn with_data(opening: String, data: String) -> String {
  let head = opening <> " " <> history.outside_data_opening <> "\n\n"
  case
    string.code_unit_size(head) + string.code_unit_size(data) <= message_limit
  {
    True -> head <> data
    False -> head <> clip(data, message_limit - string.length(head))
  }
}

fn clip(text: String, limit: Int) -> String {
  text
  |> string.to_utf_codepoints
  |> list.take(limit)
  |> string.from_utf_codepoints
}
