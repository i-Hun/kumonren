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
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Outcome(a) {
  Finished
  /// Reuse the workspace snapshot if this engine just opened the turn.
  Continue(Option(a))
}

type Entry {
  System(String)
  Note
  Reply(String)
  Other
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
  opening: fn() -> #(List(agent_loop.Message), agent_loop.TurnConfig, a),
) -> Result(Outcome(a), PortError) {
  use entries <- result.try(journal.read(send, turn))
  use #(text, prepared) <- result.try(case entries {
    [] -> {
      use text <- result.try(apply(turn, key, request, connected))
      let #(messages, config, prepared) = opening()
      let entries =
        list.append(give_instructions(messages), [
          agent_loop.assistant_message(text, "", []),
        ])
        |> list.map(agent_loop.said)
      journal.record(
        send,
        turn,
        0,
        entries,
        journal.WorktreeOpening(config),
        [],
      )
      |> result.replace(#(Some(text), Some(prepared)))
    }
    [first, _, ..rest] ->
      case kind(first) {
        System(text) -> {
          let saved = case string.ends_with(text, instruction) {
            True -> reply_before_steering(rest)
            False -> None
          }
          Ok(#(saved, None))
        }
        Note | Reply(_) | Other -> Ok(#(None, None))
      }
    [_] -> Ok(#(None, None))
  })
  case text {
    None -> Ok(Continue(prepared))
    Some(text) -> {
      let answer =
        hub_client.Answer(
          text: json.object([#("text", json.string(text))]) |> json.to_string,
          private_draft: "",
        )
      let pending = agent_loop.denied("steering_pending")
      case hub_client.finish(send, turn, answer, check: None) {
        Ok(Nil) -> Ok(Finished)
        Error(error) if error == pending -> Ok(Continue(prepared))
        Error(error) -> Error(error)
      }
    }
  }
}

fn give_instructions(
  messages: List(agent_loop.Message),
) -> List(agent_loop.Message) {
  case messages {
    [first, ..rest] -> {
      let system =
        agent_loop.read_message(
          first,
          system: fn(text) {
            agent_loop.system_message(text <> "\n\n" <> instruction)
          },
          user: fn(_) { first },
          assistant: fn(_, _, _) { first },
          tool_result: fn(_, _, _) { first },
        )
      [system, ..rest]
    }
    [] -> []
  }
}

/// An opening ends with the switch result. Once anything follows it, only the
/// normal turn loop may finish the journal.
fn reply_before_steering(entries: List(TurnEntry)) -> Option(String) {
  case entries {
    [entry, ..rest] ->
      case kind(entry), rest {
        Reply(text), [] -> Some(text)
        Note, _ -> reply_before_steering(rest)
        System(_), _ | Reply(_), [_, ..] | Other, _ -> None
      }
    [] -> None
  }
}

fn kind(entry: TurnEntry) -> Entry {
  agent_loop.read_entry(
    entry,
    said: agent_loop.read_message(
      _,
      system: System,
      user: fn(_) { Note },
      assistant: fn(text, reasoning, calls) {
        case reasoning, calls {
          "", [] -> Reply(text)
          _, _ -> Other
        }
      },
      tool_result: fn(_, _, _) { Other },
    ),
    dispatched: fn(_) { Other },
    held: fn(_) { Other },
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
