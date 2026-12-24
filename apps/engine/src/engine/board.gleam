//// The `tasks` tool: the board of the person on whose behalf the agent works.
//// The hub keeps it and decides which board it is.

import agent_loop.{type PortError, type ToolCall, type ToolReport}
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

const name = "tasks"

const description =
  "Your own board of tasks. It is kept between turns and restarts. Plan longer work here: add a task with a title; add parts of a task with part_of set to its id, and the whole waits for them. Start a task before you work on it. A running task is continued without start. Call done right after you verified the result. A task left running may have been half done: check what already happened before you repeat an action with an effect outside. Never redo a done task. drop gives a task up. list shows the board."

/// Exclusive, because its actions change the board in the order of the calls.
pub fn tool() -> agent_loop.TurnTool {
  let actions = ["list", "add", "start", "done", "drop"]
  agent_loop.exclusive_tool(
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
              #("enum", json.array(actions, json.string)),
            ]),
          ),
          #("task", text("For start, done and drop: the id of the task.")),
          #("title", text("For add: the title of the new task.")),
          #("body", text("For add: what to do, in more words.")),
          #(
            "part_of",
            text("For add: the id of the task that the new one is a part of."),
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
    True -> run(send, turn, call) |> tools.reported(call, problem_to_string)
  }
}

type Problem {
  AlreadyRunning
  NotDone(tools.Problem)
}

/// Says how to go on where the code alone does not.
fn problem_to_string(problem: Problem) -> String {
  case problem {
    AlreadyRunning ->
      "error: already_running. Do not start it again: check what was already done, continue the work and call done."
    NotDone(problem) -> tools.problem_to_string(problem)
  }
}

fn run(send: Send, turn: Turn, call: ToolCall) -> Result(String, Problem) {
  use body <- result.try(
    json.parse(call.arguments, arguments())
    |> result.map_error(fn(error) { NotDone(tools.InvalidArguments(error)) }),
  )
  hub_client.post(
    send,
    turn,
    "tasks",
    "task-" <> tools.digest(call.id),
    body,
    answer(),
  )
  |> result.map_error(refusal)
}

fn refusal(error: PortError) -> Problem {
  case agent_loop.denied_code(error) {
    Some("already_running") -> AlreadyRunning
    Some(_) | None -> NotDone(tools.HubRefused(error))
  }
}

/// The fields that the model gave, as the hub takes them.
fn arguments() -> Decoder(List(#(String, Json))) {
  let optional = fn(field, next) {
    decode.optional_field(field, None, decode.optional(decode.string), next)
  }
  use action <- decode.field("action", decode.string)
  use task <- optional("task")
  use title <- optional("title")
  use body <- optional("body")
  use part_of <- optional("part_of")
  let given =
    list.filter_map(
      [
        #("task", task),
        #("title", title),
        #("body", body),
        #("part_of", part_of),
      ],
      fn(field) {
        case field.1 {
          Some(value) -> Ok(#(field.0, json.string(value)))
          None -> Error(Nil)
        }
      },
    )
  decode.success([#("action", json.string(action)), ..given])
}

/// The hub answers with one task or with the board.
fn answer() -> Decoder(String) {
  let one = decode.at(["task"], line())
  let all = {
    use lines <- decode.field("tasks", decode.list(line()))
    decode.success(case lines {
      [] -> "the board has no tasks"
      _ -> string.join(lines, "\n")
    })
  }
  decode.one_of(one, [all])
}

fn line() -> Decoder(String) {
  use id <- decode.field("id", decode.string)
  use title <- decode.field("title", decode.string)
  use status <- decode.field("status", decode.string)
  use parts <- decode.field("parts", decode.list(decode.string))
  // A closed task in the board comes without its body.
  use body <- decode.optional_field("body", "", decode.string)
  let parts = case parts {
    [] -> ""
    _ -> " (parts: " <> string.join(parts, ", ") <> ")"
  }
  let body = case body {
    "" -> ""
    _ -> "\n  " <> string.replace(body, "\n", "\n  ")
  }
  decode.success(id <> " [" <> status <> "] " <> title <> parts <> body)
}
