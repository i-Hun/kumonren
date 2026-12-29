//// The `skills` tool: instructions that people wrote and reviewed. The hub
//// keeps them and decides which of them the turn may read.

import agent_loop.{type ToolCall, type ToolReport}
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

const name = "skills"

const description =
  "Instructions for kinds of work that your people wrote and published. list shows those you may use and what each is for; words narrows the list. read gives one, named by its scope and name from the list. create and patch write a skill of your person's own: patch a skill when you followed it and found it wrong or incomplete, create one when your person asks you to remember how to do a kind of work. patch replaces old_text, which must occur exactly once, with new_text. undo takes back the last change of a skill. The hub waits for the person when their settings require it. suggest offers a skill to the person instead, also for a team; nothing is saved until they keep it."

/// Writes can be held for the person and resumed with the same call id.
pub fn tool() -> agent_loop.TurnTool {
  offered(True)
}

pub fn read_only_tool() -> agent_loop.TurnTool {
  offered(False)
}

fn offered(writes: Bool) -> agent_loop.TurnTool {
  let #(make, about, actions) = case writes {
    True -> #(agent_loop.recorded_tool, description, [
      "list",
      "read",
      "suggest",
      "create",
      "patch",
      "undo",
    ])
    False -> #(
      agent_loop.shared_tool,
      "List and read published skills, or suggest a skill for the person to review. Nothing is saved.",
      ["list", "read", "suggest"],
    )
  }
  make(
    name,
    about,
    json.object([
      #("type", json.string("object")),
      #(
        "properties",
        json.object([
          #(
            "action",
            json.object([
              #("type", json.string("string")),
              #("enum", json.array(actions, json.string)),
            ]),
          ),
          #("words", text("For list: words of the name or the description.")),
          #("scope", text("For read: the scope of the skill.")),
          #(
            "name",
            text(
              "The name of the skill, in a-z, 0-9 and hyphens; not for list.",
            ),
          ),
          #(
            "description",
            text("For suggest and create: what it is for and when to use it."),
          ),
          #(
            "instructions",
            text("For suggest and create: how to do the work, in Markdown."),
          ),
          #("old_text", text("For patch: the text to replace.")),
          #("new_text", text("For patch: what replaces it.")),
          #("file", text("For patch: the file, SKILL.md when left out.")),
          #(
            "files",
            json.object([
              #("type", json.string("array")),
              #(
                "description",
                json.string("For create: more text files of the skill."),
              ),
              #(
                "items",
                json.object([
                  #("type", json.string("object")),
                  #(
                    "properties",
                    json.object([
                      #("path", text("Relative to the skill.")),
                      #("text", text("The content.")),
                    ]),
                  ),
                  #("required", json.array(["path", "text"], json.string)),
                  #("additionalProperties", json.bool(False)),
                ]),
              ),
            ]),
          ),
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
        Ok(None) -> agent_loop.needs_human(call.id)
        Ok(Some(content)) -> agent_loop.returned(call.id, content)
        Error(problem) ->
          agent_loop.errored(call.id, tools.problem_to_string(problem))
      }
  }
}

fn run(
  send: Send,
  turn: Turn,
  call: ToolCall,
) -> Result(Option(String), tools.Problem) {
  use body <- result.try(
    json.parse(call.arguments, arguments())
    |> result.map_error(tools.InvalidArguments),
  )
  hub_client.post(
    send,
    turn,
    "skills",
    "skills-" <> tools.digest(call.id),
    body,
    answer(),
  )
  |> result.map_error(tools.HubRefused)
}

fn answer() -> Decoder(Option(String)) {
  use state <- decode.optional_field("state", "done", decode.string)
  case state {
    "waiting" -> decode.success(None)
    "done" -> decode.at(["content"], decode.map(decode.string, Some))
    _ -> decode.failure(None, "skill reply")
  }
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
  use description <- optional("description")
  use instructions <- optional("instructions")
  use old_text <- optional("old_text")
  use new_text <- optional("new_text")
  use file <- optional("file")
  let entry = {
    use path <- decode.field("path", decode.string)
    use text <- decode.field("text", decode.string)
    decode.success(
      json.object([#("path", json.string(path)), #("text", json.string(text))]),
    )
  }
  use files <- decode.optional_field(
    "files",
    None,
    decode.optional(decode.list(entry)),
  )
  let given =
    list.filter_map(
      [
        #("words", words),
        #("scope", scope),
        #("name", name),
        #("description", description),
        #("instructions", instructions),
        #("old_text", old_text),
        #("new_text", new_text),
        #("file", file),
      ],
      fn(field) {
        case field.1 {
          Some(value) -> Ok(#(field.0, json.string(value)))
          None -> Error(Nil)
        }
      },
    )
  let files = case files {
    Some(files) -> [#("files", json.preprocessed_array(files))]
    None -> []
  }
  decode.success(
    list.flatten([[#("action", json.string(action))], given, files]),
  )
}
