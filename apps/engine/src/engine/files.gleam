//// The files of a conversation: `get_file` copies one from the hub into the
//// sandbox, `send_file` gives one from the sandbox to the person. The model sees
//// names and paths, never the content.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnTool,
}
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

const get_file = "get_file"

const send_file = "send_file"

/// Their calls run commands in the sandbox.
pub const names = [get_file, send_file]

/// The hub has the same limit.
const byte_limit = 10_000_000

/// Characters of the id in the path of a copy. They keep apart two files of one
/// name.
const id_characters = 12

type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

pub fn offered() -> List(TurnTool) {
  [
    agent_loop.exclusive_tool(
      get_file,
      "Copy a file of this conversation into the sandbox and get its path. A line [attached file ID: name, N bytes] in a message stands for a file that the person attached. A changed copy is replaced by the original. Without an id you get the list of the newest 100 files of the conversation, those that you sent in earlier turns too.",
      tools.object(
        [#("file", tools.field("string", "The ID of the file."))],
        [],
      ),
    ),
    agent_loop.exclusive_tool(
      send_file,
      "Give the person a finished file, up to 10 MB: they download it from the conversation as it is now. Nothing else in the sandbox reaches them. Send what they asked for and name it in your answer.",
      tools.object(
        [#("path", tools.field("string", "The file in the sandbox."))],
        ["path"],
      ),
    ),
  ]
}

/// Runs a call of these tools, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  let hub = Hub(send, turn, key: "files-" <> tools.digest(call.id))
  case call.name {
    name if name == get_file ->
      tools.with_arguments(call, optional_file(), get(hub, run, _))
      |> tools.reported(call)
    name if name == send_file ->
      tools.with_arguments(
        call,
        decode.at(["path"], decode.string),
        give(hub, run, _),
      )
      |> tools.reported(call)
    _ -> otherwise()
  }
}

/// Where one call asks. Its requests may be repeated: the hub keeps the same
/// file of a turn once.
type Hub {
  Hub(send: Send, turn: Turn, key: String)
}

fn ask(
  hub: Hub,
  action: String,
  fields: List(#(String, Json)),
  decoder: Decoder(a),
) -> Result(a, String) {
  let body = [#("action", json.string(action)), ..fields]
  hub_client.post(hub.send, hub.turn, "files", hub.key, body, decoder)
  |> tools.described
}

fn optional_file() -> Decoder(Option(String)) {
  use id <- decode.optional_field("file", None, decode.optional(decode.string))
  decode.success(id)
}

fn get(hub: Hub, run: Run, id: Option(String)) -> Result(String, String) {
  case id {
    None | Some("") ->
      ask(hub, "list", [], decode.at(["content"], decode.string))
    Some(id) -> copy(hub, run, id)
  }
}

fn copy(hub: Hub, run: Run, id: String) -> Result(String, String) {
  let file = {
    use name <- decode.field("name", decode.string)
    use content <- decode.field("content", decode.string)
    decode.success(#(name, content))
  }
  use #(name, encoded) <- result.try(
    ask(hub, "read", [#("file", json.string(id))], file),
  )
  use content <- result.try(
    bit_array.base64_decode(encoded)
    |> result.replace_error("error: invalid_reply"),
  )
  let path = "files/" <> string.slice(id, 0, id_characters) <> "/" <> name
  use Nil <- result.map(agent_loop.write_sandbox_file(run, path, content))
  "saved as " <> path <> size(content)
}

fn give(hub: Hub, run: Run, path: String) -> Result(String, String) {
  use content <- result.try(agent_loop.read_sandbox_file(run, path, byte_limit))
  let fields = [
    #("name", json.string(path)),
    #("content", json.string(bit_array.base64_encode(content, True))),
  ]
  use name <- result.map(
    ask(hub, "send", fields, decode.at(["name"], decode.string)),
  )
  "the person can download " <> name <> size(content)
}

fn size(content: BitArray) -> String {
  ", " <> int.to_string(bit_array.byte_size(content)) <> " bytes"
}
