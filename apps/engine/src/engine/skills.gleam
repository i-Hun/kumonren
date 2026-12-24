//// The `skills` tool: instructions that people wrote and reviewed. The hub
//// keeps them and decides which of them the turn may read.

import agent_loop.{type ToolCall, type ToolReport}
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result

const name = "skills"

const description =
  "Instructions for kinds of work that your people wrote and published. list shows those you may use and what each is for; words narrows the list. read gives one, named by its scope and name from the list."

pub fn tool() -> agent_loop.TurnTool {
  agent_loop.shared_tool(
    name,
    description,
    json.object([
      #("type", json.string("object")),
      #(
        "properties",
        json.object([
          #(
            "action",
            json.object([
              #("type", json.string("string")),
              #("enum", json.array(["list", "read"], json.string)),
            ]),
          ),
          #("words", text("For list: words of the name or the description.")),
          #("scope", text("For read: the scope of the skill.")),
          #("name", text("For read: the name of the skill.")),
        ]),
      ),
      #("required", json.array(["action"], json.string)),
      #("additionalProperties", json.bool(False)),
    ]),
  )
}

fn text(description: String) -> Json {
  json.object([
    #("type", json.string("string")),
    #("description", json.string(description)),
  ])
}

/// Runs a call of `tool`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name == name {
    False -> otherwise()
    True ->
      case run(send, turn, call) {
        Ok(content) -> agent_loop.returned(call.id, content)
        Error(message) -> agent_loop.errored(call.id, message)
      }
  }
}

fn run(send: Send, turn: Turn, call: ToolCall) -> Result(String, String) {
  use body <- result.try(
    json.parse(call.arguments, arguments())
    |> result.replace_error("error: invalid arguments"),
  )
  hub_client.post(
    send,
    turn,
    "skills",
    "skills-" <> tools.digest(call.id),
    body,
    decode.at(["content"], decode.string),
  )
  |> tools.described
}

/// The fields that the model gave, as the hub takes them.
fn arguments() -> Decoder(List(#(String, Json))) {
  let optional = fn(field, next) {
    decode.optional_field(field, None, decode.optional(decode.string), next)
  }
  use action <- decode.field("action", decode.string)
  use words <- optional("words")
  use scope <- optional("scope")
  use name <- optional("name")
  let given =
    list.filter_map(
      [#("words", words), #("scope", scope), #("name", name)],
      fn(field) {
        case field.1 {
          Some(value) -> Ok(#(field.0, json.string(value)))
          None -> Error(Nil)
        }
      },
    )
  decode.success([#("action", json.string(action)), ..given])
}
