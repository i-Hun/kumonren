//// Signed Hub claims and calls for the named memory scenarios.

import gleam/http.{type Method}
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/agent_support
import hub/context.{type Context}
import hub/delegation_support as split
import hub/send_support
import hub/support.{type Turn, Turn}
import wisp/simulate

pub const scope = "personal/local"

pub fn api(
  context: Context,
  method: Method,
  path: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  simulate.request(method, "/api/v1" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> simulate.json_body(json.object(fields))
  |> support.send(context, _)
}

pub fn publish(context: Context) -> String {
  let name = support.fresh("agent")
  agent_support.publish(
    context.database,
    scope,
    name,
    1,
    "tools: [recall, remember]\n",
    "Careful notes.",
  )
  name
}

pub fn remember(context: Context, turn: Turn, text: String) -> String {
  let assert "remembered, id: " <> id =
    call(context, turn, "remember", "text", text)
  id
}

pub fn start(context: Context, agent: Option(String)) -> #(Turn, String) {
  let session = support.fresh("named-memory")
  case agent {
    Some(name) -> agent_support.asked(context, session, "person/local/" <> name)
    None -> {
      let #(key, body) = support.open_and_claim(context, session)
      #(
        Turn(
          support.text_of(body, "turn_id"),
          support.text_of(body, "token"),
          key,
        ),
        body,
      )
    }
  }
}

pub fn call(
  context: Context,
  turn: Turn,
  tool: String,
  field: String,
  value: String,
) -> String {
  tool_call(context, turn, tool, field, value) |> send_support.content
}

pub fn tool_call(
  context: Context,
  turn: Turn,
  tool: String,
  field: String,
  value: String,
) -> #(Int, String) {
  let arguments = json.object([#(field, json.string(value))]) |> json.to_string
  support.call(context, turn, turn.token, "send", tool, [
    #("call_id", json.string(tool)),
    #("tool", json.string(tool)),
    #("arguments", json.string(arguments)),
  ])
}

pub fn finish(context: Context, turn: Turn) -> Nil {
  split.finish(context, turn, "Done")
}
