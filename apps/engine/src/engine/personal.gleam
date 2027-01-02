//// The personal agent: it answers the message of a person. With a sandbox it
//// works there with files and commands; without one it has only the tools that
//// the hub serves.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnEntry,
}
import engine/assignment.{
  type Assignment, type NoAnswer, Assignment, EmptyAnswer, KeyedRecovery,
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
import engine/worktree_scope
import gleam/dict.{type Dict}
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
  scope: worktree_scope.Scope,
) -> Assignment {
  let prefix = worktree_scope.prefix(scope)
  let run = fn(command: String, seconds: Int) -> Result(
    SandboxOutput,
    SandboxFailure,
  ) {
    sandbox.run(launcher, door, command, seconds)
  }
  let user_files = fn(command, seconds) { run(prefix <> command, seconds) }
  let Guidance(prompt:, tools: offered) = guidance.with_sandbox(turn)
  let loaded = plugins.load(turn, launcher, door)
  // These make calls of their own, which no hook would see.
  let #(batched, scripts) = case loaded.hooks, loaded.unread {
    [], [] -> #(call_files.offered(turn), script_calls.offered(turn))
    _, _ -> #([], [])
  }
  let tools = list.flatten([offered, batched, scripts, plugins.offered(loaded)])
  let script_offered = scripts != []
  let unavailable = fn(call: ToolCall) {
    agent_loop.errored(call.id, "error: unknown tool")
  }
  let agent =
    answering(
      send,
      turn,
      Guidance(
        prompt: prompt <> worktree_scope.notice(scope) <> plugins.notice(loaded),
        tools:,
      ),
      execute: fn(call) {
        use <- plugins.run_or(loaded, run, call, before: fn() {
          checkpoint.of_turn(turn, door, run)
        })
        use <- checkpoint.before(turn, door, run, call)
        use <- call_files.run_or(send, turn, user_files, call)
        use <- script_calls.run_or(send, turn, launcher, door, prefix, call)
        use <- images.run_or(send, turn, user_files, call)
        use <- files.run_or(send, turn, user_files, call)
        use <- task_change.run_or(send, turn, call)
        use <- task_checkout.run_or(send, turn, run, call)
        use <- keyed_bash.run_or(launcher, door, prefix, call)
        // A process outlives its call, so it stays open for a stop to end.
        let _ = agent_loop.starts_process(call) && commands.enter(door)
        agent_loop.run_sandbox_tool_in(run, call, prefix)
      },
      journal_read: fn(entries) {
        let open = unfinished(entries, plugins.names(loaded))
        dict.each(open, fn(_, _) { commands.enter(door) })
        commands.leave(door)
        case script_offered {
          True -> Nil
          False ->
            dict.each(open, fn(id, kind) {
              case kind {
                Script -> script_calls.discard(turn, launcher, door, id)
                Foreground | Background -> Nil
              }
            })
        }
      },
    )
  // The hooks stand in front of every call, those of the hub too.
  Assignment(
    ..agent,
    execute: fn(call) {
      case is_script(call) && !script_offered {
        True -> unavailable(call)
        False ->
          plugin_hooks.guarded(loaded, run, call, keyed_bash.after_hook(
            call,
            agent.execute,
            _,
          ))
      }
    },
    resume_keyed: Some(
      KeyedRecovery(
        bash: fn(call, already_open) {
          keyed_bash.resume(launcher, door, call, already_open)
        },
        matches: is_script,
        run: fn(call, _) {
          case script_offered {
            True -> script_calls.resume(send, turn, launcher, door, call)
            False -> [unavailable(call)]
          }
        },
      ),
    ),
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

fn is_script(call: ToolCall) -> Bool {
  call.name == script_calls.name
}

type CommandKind {
  Foreground
  Background
  Script
}

/// A lost reply or a result synthesized after a crash leaves the command open,
/// and so does the start of a background process. A script is also still live
/// after a child call was held.
fn unfinished(
  entries: List(TurnEntry),
  added: List(String),
) -> Dict(String, CommandKind) {
  let base = list.map(agent_loop.sandbox_tools(), fn(tool) { tool.name })
  let names =
    list.flatten([
      [images.name, call_files.name, task_checkout.name],
      files.names,
      base,
      added,
    ])
  let #(_, open) = {
    use state, entry <- list.fold(entries, #(dict.new(), dict.new()))
    let #(asked, open) = state
    let ended = fn(call_id) { #(asked, dict.delete(open, call_id)) }
    agent_loop.read_entry(
      entry,
      said: agent_loop.read_message(
        _,
        system: fn(_) { state },
        user: fn(_) { state },
        assistant: fn(_, _, calls) {
          let asked =
            list.fold(calls, asked, fn(known, call) {
              case is_script(call), agent_loop.starts_process(call) {
                True, _ -> dict.insert(known, call.id, Script)
                False, True -> dict.insert(known, call.id, Background)
                False, False ->
                  case list.contains(names, call.name) {
                    True -> dict.insert(known, call.id, Foreground)
                    False -> known
                  }
              }
            })
          #(asked, open)
        },
        tool_result: fn(call_id, content, _) {
          let still_open = case dict.get(open, call_id) {
            Error(Nil) | Ok(Background) -> True
            Ok(Foreground) -> agent_loop.sandbox_outcome_unknown(content)
            Ok(Script) ->
              agent_loop.sandbox_outcome_unknown(content)
              || string.ends_with(content, script_calls.cleanup_pending)
          }
          case still_open {
            True -> state
            False -> ended(call_id)
          }
        },
      ),
      dispatched: fn(call_id) {
        case dict.get(asked, call_id) {
          Ok(kind) -> #(asked, dict.insert(open, call_id, kind))
          Error(Nil) -> state
        }
      },
      held: fn(call_id) {
        case dict.get(open, call_id) {
          Ok(Script) | Error(Nil) -> state
          Ok(Foreground) | Ok(Background) -> ended(call_id)
        }
      },
    )
  }
  open
}
