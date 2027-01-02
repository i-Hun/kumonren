//// Published disclosure policy through the model's call tool and the gateway.

import gleam/list
import gleam/string
import hub/mcp/tools_support.{Says}
import hub/send_support

const failure =
  "\"result\":{\"isError\":true,\"_meta\":{\"show_error_text\":true},\"content\":[{\"type\":\"text\",\"text\":\"try a different customer id\"}],\"structuredContent\":{\"id\":7,\"name\":\"PRIVATE\"}}"

const schema =
  "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\"}}}"

pub fn omitted_or_false_error_text_keeps_schema_filtering_test() -> Nil {
  use hub <- tools_support.hub(Says(failure))
  tools_support.text("ask")
  |> string.replace("{\"type\":\"string\"}", schema)
  |> string.replace(
    "\"mode\":\"ask\"",
    "\"show_error_text\":false,\"mode\":\"ask\"",
  )
  |> tools_support.publish(hub, _)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  use #(id, tool) <- list.each([#("c1", "drop"), #("c2", "find")])
  let reply = tools_support.call(hub, turn, id, tool, "{}")
  assert send_support.content(reply)
    == "the tool failed: {\"id\":7}\n[the answer had more, which you may not see]"
}

pub fn published_opt_in_shows_diagnostics_after_allow_or_approval_test() -> Nil {
  use hub <- tools_support.hub(Says(failure))
  tools_support.text("ask")
  |> string.replace("{\"type\":\"string\"}", schema)
  |> string.replace("\"mode\":", "\"show_error_text\":true,\"mode\":")
  |> tools_support.publish(hub, _)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  use #(id, tool) <- list.each([#("c1", "drop"), #("c2", "find")])
  let reply = tools_support.call(hub, turn, id, tool, "{}")
  assert send_support.content(reply)
    == "the tool failed: try a different customer id"
  assert tools_support.call(hub, turn, id, tool, "{}") == reply
}
