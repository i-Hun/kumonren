//// The personal agent: it answers the message of a person. With a sandbox it
//// works there with files and commands; without one it has only the tools that
//// the hub serves.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnEntry,
}
import engine/assignment.{
  type Assignment, type NoAnswer, Assignment, EmptyAnswer,
}
import engine/board
import engine/call_files
import engine/checkpoint
import engine/commands.{type Commands}
import engine/files
import engine/guidance.{type Guidance, Guidance}
import engine/hub_client.{type Answer, type Send, type Turn}
import engine/images
import engine/keyed_bash
import engine/launcher.{type Launcher}
import engine/plugin_hooks
import engine/plugins
import engine/sandbox
import engine/script_calls
import engine/sending
import engine/skills
import engine/task_change
import engine/task_checkout
import engine/tools
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string

/// `door` counts one open command more than it knows of, until the journal is
/// read.
pub fn assignment(
  send: Send,
  turn: Turn,
  launcher: Launcher,
  door: Commands,
) -> Assignment {
  let run = fn(command: String, seconds: Int) -> Result(
    SandboxOutput,
    SandboxFailure,
  ) {
    sandbox.run(launcher, door, command, seconds)
  }
  let Guidance(prompt:, tools: offered) = guidance.with_sandbox(turn)
  let loaded = plugins.load(turn, launcher, door)
  // These make calls of their own, which no hook would see.
  let batched = case loaded.hooks, loaded.unread {
    [], [] -> list.append(call_files.offered(turn), script_calls.offered(turn))
    _, _ -> []
  }
  let tools = list.flatten([offered, batched, plugins.offered(loaded)])
  let agent =
    answering(
      send,
      turn,
      Guidance(prompt: prompt <> plugins.notice(loaded), tools:),
      execute: fn(call) {
        use <- plugins.run_or(loaded, run, call, before: fn() {
          checkpoint.of_turn(turn, run)
        })
        use <- checkpoint.before(turn, run, call)
        use <- call_files.run_or(send, turn, run, call)
        use <- script_calls.run_or(send, turn, run, call)
        use <- images.run_or(send, turn, run, call)
        use <- files.run_or(send, turn, run, call)
        use <- task_change.run_or(send, turn, call)
        use <- task_checkout.run_or(send, turn, run, call)
        use <- keyed_bash.run_or(launcher, door, call)
        // A process outlives its call, so it stays open for a stop to end.
        let _ = agent_loop.starts_process(call) && commands.enter(door)
        agent_loop.run_sandbox_tool(run, call)
      },
      journal_read: fn(entries) {
        list.each(unfinished(entries, plugins.names(loaded)), fn(_) {
          commands.enter(door)
        })
        commands.leave(door)
      },
    )
  // The hooks stand in front of every call, those of the hub too.
  Assignment(
    ..agent,
    execute: fn(call) {
      plugin_hooks.guarded(loaded, run, call, keyed_bash.after_hook(
        call,
        agent.execute,
        _,
      ))
    },
    resume_keyed: Some(fn(call, already_open) {
      keyed_bash.resume(launcher, door, call, already_open)
    }),
  )
}

/// The same agent on an installation without a launcher.
pub fn without_sandbox(send: Send, turn: Turn) -> Assignment {
  answering(
    send,
    turn,
    guidance.without_sandbox(turn),
    // The loop refuses a call of a tool that it was not given before this.
    execute: fn(call) { agent_loop.errored(call.id, "error: unknown tool") },
    journal_read: fn(_) { Nil },
  )
}

/// What both have in common: the opening, the tools of the hub and the answer.
/// `execute` gets the calls that are not for the hub.
fn answering(
  send: Send,
  turn: Turn,
  guidance: Guidance,
  execute execute: fn(ToolCall) -> ToolReport,
  journal_read journal_read: fn(List(TurnEntry)) -> Nil,
) -> Assignment {
  let Guidance(prompt:, tools: offered) = guidance
  Assignment(
    opening: [
      agent_loop.system_message(prompt),
      agent_loop.user_message(turn.question),
    ],
    tools: list.append(offered, sending.offered(turn)),
    execute: fn(call) {
      use <- sending.run_or(send, turn, call)
      use <- tools.run_or(send, turn, call)
      use <- board.run_or(send, turn, call)
      use <- skills.run_or(send, turn, call)
      execute(call)
    },
    journal_read:,
    resume_keyed: None,
    answer: fn(_, text) { answer(text) },
  )
}

fn answer(text: String) -> Result(Answer, NoAnswer) {
  case string.trim(text) {
    "" -> Error(EmptyAnswer)
    _ ->
      Ok(hub_client.Answer(
        text: json.object([#("text", json.string(text))]) |> json.to_string,
        private_draft: "",
      ))
  }
}

/// A lost reply or a result synthesized after a crash leaves the command open,
/// and so does the start of a background process.
fn unfinished(entries: List(TurnEntry), added: List(String)) -> List(String) {
  let base = list.map(agent_loop.sandbox_tools(), fn(tool) { tool.name })
  let names =
    list.flatten([
      [images.name, call_files.name, script_calls.name, task_checkout.name],
      files.names,
      base,
      added,
    ])
  let #(_, _, open) = {
    use state, entry <- list.fold(entries, #([], [], []))
    let #(asked, starts, open) = state
    let ended = fn(call_id) {
      #(asked, starts, list.filter(open, fn(other) { other != call_id }))
    }
    agent_loop.read_entry(
      entry,
      said: agent_loop.read_message(
        _,
        system: fn(_) { state },
        user: fn(_) { state },
        assistant: fn(_, _, calls) {
          let ours =
            list.filter(calls, fn(call) { list.contains(names, call.name) })
            |> list.map(fn(call) { call.id })
          let background =
            list.filter(calls, agent_loop.starts_process)
            |> list.map(fn(call) { call.id })
          #(list.append(ours, asked), list.append(background, starts), open)
        },
        tool_result: fn(call_id, content, _) {
          let unknown = agent_loop.sandbox_outcome_unknown(content)
          case unknown || list.contains(starts, call_id) {
            True -> state
            False -> ended(call_id)
          }
        },
      ),
      dispatched: fn(call_id) {
        case list.contains(asked, call_id) {
          True -> #(asked, starts, [call_id, ..open])
          False -> state
        }
      },
      held: ended,
    )
  }
  open
}
