//// Runs a call of the `tasks` tool: `board_request` offers it and
//// `board_answer` words what the hub answers.

import agent_loop.{type ToolCall, type ToolReport}
import engine/board_answer
import engine/board_request
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/option.{None, Some}
import gleam/result

/// Runs a call of `tool`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name == board_request.name {
    False -> otherwise()
    True -> run(send, turn, call) |> tools.reported(call, problem_to_string)
  }
}

/// Says how to go on where the code alone does not.
fn problem_to_string(problem: tools.Problem) -> String {
  let code = case problem {
    tools.InvalidArguments(_) -> None
    tools.HubRefused(error) -> agent_loop.denied_code(error)
  }
  let advice = case code {
    Some("already_running") ->
      ". Do not start it again: check what was already done, continue the work and call done."
    Some("ask_the_person") ->
      ". The person decides this: do not do it another way, ask them in your reply."
    Some("task_model_mismatch") ->
      ". Do not work on this task here. List the board and ask the person to continue in a chat with the task's model."
    Some("model_not_selected")
    | Some("model_unavailable")
    | Some("invalid_model") ->
      ". Do not substitute another model. List the choices and ask the person which model to use."
    Some(_) | None -> ""
  }
  tools.problem_to_string(problem) <> advice
}

fn run(
  send: Send,
  turn: Turn,
  call: ToolCall,
) -> Result(String, tools.Problem) {
  use body <- tools.with_arguments(call, board_request.arguments())
  hub_client.post(
    send,
    turn,
    "tasks",
    "task-" <> tools.digest(call.id),
    body,
    board_answer.decoder(turn.model),
  )
  |> result.map_error(tools.HubRefused)
}
