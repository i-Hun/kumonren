//// A trusted opening command is not a model request. Journal its result before
//// finishing so a replacement engine can report exactly the same answer.

import agent_loop.{type PortError, type TurnEntry}
import engine/commands.{type Commands}
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/launcher.{type Launcher}
import engine/sandbox
import engine/worktree_claim.{type Request, Invalid, Off, Select}
import engine/worktree_fs
import gleam/bool
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result

pub type Outcome {
  Finished
  /// The hub has corrections pending, or a normal model turn already began.
  Continue
}

const instruction =
  "The engine answered the opening worktree command. If there is a correction, answer it as a follow-up; corrections cannot change the selected checkout."

const unavailable =
  "The kept sandbox is unavailable. No worktree selection was changed."

pub fn run(
  send: Send,
  turn: Turn,
  key: String,
  request: Request,
  connected: Option(#(Launcher, Commands)),
) -> Result(Outcome, PortError) {
  use entries <- result.try(journal.read(send, turn))
  use text <- result.try(case entries {
    [] -> {
      use text <- result.try(apply(turn, key, request, connected))
      let entries = [
        agent_loop.said(agent_loop.system_message(instruction)),
        agent_loop.said(agent_loop.user_message(turn.question)),
        agent_loop.said(agent_loop.assistant_message(text, "", [])),
      ]
      journal.record(send, turn, 0, entries, journal.Record, [])
      |> result.replace(Some(text))
    }
    [system, _, reply] ->
      case text_in(system, False) == Some(instruction) {
        True -> Ok(text_in(reply, True))
        False -> Ok(None)
      }
    [_, ..] -> Ok(None)
  })
  case text {
    None -> Ok(Continue)
    Some(text) -> {
      let answer =
        hub_client.Answer(
          text: json.object([#("text", json.string(text))]) |> json.to_string,
          private_draft: "",
        )
      let pending = agent_loop.denied("steering_pending")
      case hub_client.finish(send, turn, answer, check: None) {
        Ok(Nil) -> Ok(Finished)
        Error(error) if error == pending -> Ok(Continue)
        Error(error) -> Error(error)
      }
    }
  }
}

fn text_in(entry: TurnEntry, assistant: Bool) -> Option(String) {
  agent_loop.read_entry(
    entry,
    said: agent_loop.read_message(
      _,
      system: fn(text) {
        case assistant {
          False -> Some(text)
          True -> None
        }
      },
      user: fn(_) { None },
      assistant: fn(text, _, _) {
        case assistant {
          True -> Some(text)
          False -> None
        }
      },
      tool_result: fn(_, _, _) { None },
    ),
    dispatched: fn(_) { None },
    held: fn(_) { None },
  )
}

fn apply(
  turn: Turn,
  key: String,
  request: Request,
  connected: Option(#(Launcher, Commands)),
) -> Result(String, PortError) {
  use <- bool.guard(
    request == Invalid,
    Ok(
      "Use `/worktree off` or `/worktree <full 40-digit lowercase commit SHA>`.",
    ),
  )
  case turn.sandbox, connected {
    Some(hub_client.Sandbox(home: hub_client.Kept, ..)), Some(#(launcher, door))
    ->
      case launcher.state() {
        Ok(launcher.Running) | Ok(launcher.Stopped) ->
          switch(key, request, fn(command, seconds) {
            sandbox.run(launcher, door, command, seconds)
          })
        Ok(launcher.Absent)
        | Ok(launcher.Changing)
        | Ok(launcher.Broken)
        | Error(_) -> Ok(unavailable)
      }
    None, None
    | None, Some(_)
    | Some(hub_client.Sandbox(..)), None
    | Some(hub_client.Sandbox(home: hub_client.OneTurn, ..)), Some(_)
    | Some(hub_client.Sandbox(home: hub_client.MainBusy, ..)), Some(_)
    | Some(hub_client.Sandbox(home: hub_client.TaskDisk, ..)), Some(_)
    -> Ok(unavailable)
  }
}

fn switch(
  key: String,
  request: Request,
  run: worktree_fs.Run,
) -> Result(String, PortError) {
  let result = case request {
    Off ->
      worktree_fs.off(run, key)
      |> result.replace(
        "Worktree selection is off. This conversation is back in the usual sandbox directory; its checkouts were kept.",
      )
    Select(commit) ->
      worktree_fs.select(run, key, commit)
      |> result.replace(
        "This conversation now uses an isolated checkout based on `"
        <> commit
        <> "`.",
      )
    Invalid ->
      Ok(
        "Use `/worktree off` or `/worktree <full 40-digit lowercase commit SHA>`.",
      )
  }
  case result {
    // The shell may still be running or may have published before disconnect.
    // Leave the turn retryable. Reapplying the same switch is idempotent.
    Error(problem) -> {
      let unknown = worktree_fs.SandboxFailure(agent_loop.sandbox_unavailable)
      case problem == unknown {
        True -> Error(agent_loop.unavailable())
        False -> Ok(worktree_fs.message(problem))
      }
    }
    Ok(answer) -> Ok(answer)
  }
}
