//// One private Git checkout for a running task on the person's disk. The hub
//// chooses the board; the sandbox sees only a digest and a commit, never an id.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
}
import change_github
import engine/hub_client.{type Send, type Turn}
import engine/isolated_checkout
import engine/tools
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result

pub const name = "task_checkout"

const description =
  "Prepare or resume a running personal task's own checkout of the local Git repository project. Use the same pinned commit on retries. For every task edit use the returned relative path; cd there in each shell call. Never edit project for the task."

fn allowed(turn: Turn) -> Bool {
  case turn.sandbox {
    None -> False
    Some(disk) ->
      disk.home == hub_client.Kept && turn.agent == None && turn.reports == []
  }
}

pub fn offered(turn: Turn) -> List(agent_loop.TurnTool) {
  use <- bool.guard(!allowed(turn), [])
  let parameters =
    tools.object(
      [
        #("task", tools.field("string", "The running task id from tasks list.")),
        #(
          "commit",
          tools.field(
            "string",
            "Full commit SHA in project: 40 lowercase hexadecimal digits.",
          ),
        ),
      ],
      ["task", "commit"],
    )
  [agent_loop.exclusive_tool(name, description, parameters)]
}

type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

pub fn run_or(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name == name {
    False -> otherwise()
    True -> checkout(send, turn, run, call) |> tools.reported(call, message)
  }
}

type Problem {
  NotPersonal
  InvalidRequest
  Refused(tools.Problem)
  NotRunning
  OtherModel
  NoOutput(SandboxFailure)
  TimedOut
  UnsafeCheckout
  UnavailableCommit
  Failed
}

fn message(problem: Problem) -> String {
  case problem {
    NotPersonal -> "error: a personal persistent sandbox is required"
    InvalidRequest -> "error: give a task id and a full lowercase commit SHA"
    Refused(problem) -> tools.problem_to_string(problem)
    NotRunning -> "error: no such running task on your board"
    OtherModel -> "error: use a chat with the task's model for this checkout"
    // The loop and restart accounting recognize this exact journal text.
    NoOutput(failure) if failure == agent_loop.sandbox_unavailable ->
      "no answer from the sandbox: the call may have run, check before you repeat it"
    NoOutput(_) -> "error: the sandbox did not run the checkout"
    TimedOut -> "error: checkout timed out; retry with the same task and commit"
    UnsafeCheckout ->
      "error: unsafe checkout or different task or base; inspect it without resetting"
    UnavailableCommit -> "error: project must contain the exact local commit"
    Failed -> "error: could not prepare the local task checkout"
  }
}

fn checkout(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
) -> Result(String, Problem) {
  use <- bool.guard(!allowed(turn), Error(NotPersonal))
  let fields = decode.dict(decode.string, decode.string)
  use fields <- result.try(
    tools.arguments(call, fields) |> result.map_error(Refused),
  )
  use #(task, commit) <- result.try(
    case
      dict.size(fields),
      dict.get(fields, "task"),
      dict.get(fields, "commit")
    {
      2, Ok(task), Ok(commit) if task != "" -> Ok(#(task, commit))
      _, _, _ -> Error(InvalidRequest)
    },
  )
  use <- bool.guard(!isolated_checkout.hex(commit, 40), Error(InvalidRequest))
  let item = {
    use id <- decode.field("id", decode.string)
    use status <- decode.field("status", decode.string)
    use model <- decode.field("model", decode.optional(decode.string))
    decode.success(#(id, status, model))
  }
  use running <- result.try(
    hub_client.post(
      send,
      turn,
      "tasks",
      "checkout-" <> tools.digest(call.id),
      [#("action", json.string("checkout")), #("task", json.string(task))],
      decode.at(["task"], item),
    )
    |> result.map_error(fn(error) { Refused(tools.HubRefused(error)) }),
  )
  use <- bool.guard(
    running.0 != task || running.1 != "running",
    Error(NotRunning),
  )
  use <- bool.guard(running.2 != Some(turn.model), Error(OtherModel))
  let key = change_github.task_key(task)
  let root = ".kumonren/tasks/" <> key
  let path = root <> "/work"
  use output <- result.try(
    run(command(key, root, commit), 120) |> result.map_error(NoOutput),
  )
  use <- bool.guard(output.ending != agent_loop.exited, Error(TimedOut))
  case output.exit_code {
    0 ->
      Ok(
        "path: "
        <> path
        <> "\npinned commit: "
        <> commit
        <> "\nUse this path for every task edit. In each shell call: cd "
        <> path
        <> " && ...",
      )
    41 -> Error(UnsafeCheckout)
    42 -> Error(UnavailableCommit)
    _ -> Error(Failed)
  }
}

fn command(key: String, root: String, commit: String) -> String {
  isolated_checkout.command(
    [key, root, commit],
    isolated_checkout.locking
      <> isolated_checkout.prepare
      <> "for dir in .kumonren .kumonren/tasks \"$2\"; do
  ensure_directory \"$dir\"
done
lock_directory \"$2\"
prepare \"$2\" \"$3\" "
      <> change_github.branch_prefix
      <> "$1 kumonren-task \"kumonren:$1:$3\"
",
  )
}
