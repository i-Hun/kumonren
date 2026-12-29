//// The hooks of the plugins, in front of every call.

import agent_loop.{type SandboxOutput, type ToolCall, type ToolReport}
import engine/plugin_manifest as manifest
import engine/plugins.{type Plugins}
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/string

const hook_seconds = "30"

/// In front of what a hook answers: a shell may warn before it runs a command.
const answer_mark = "kumonren-hook\n"

/// The calls that are left to repair a plugin.
const repair_tools = ["read", "write", "edit"]

/// Why a hook lets no call through.
type Refusal {
  /// It said no.
  Blocked(reason: String)
  /// It broke, and names its plugin.
  Failed(plugin: String)
  /// The call did not reach it.
  Unchecked(reason: String)
}

/// Asks every hook about a call, one after another, each with the arguments
/// that the one before left. A hook that cannot answer blocks the call, unless
/// the call repairs a file of a plugin.
pub fn guarded(
  plugins: Plugins,
  run: plugins.Run,
  call: ToolCall,
  execute: fn(ToolCall) -> ToolReport,
) -> ToolReport {
  use <- bool.lazy_guard(
    plugins.unread != [] && !list.contains(repair_tools, call.name),
    fn() {
      agent_loop.errored(
        call.id,
        "error: blocked: a hook may be in a plugin that cannot be read ("
          <> string.join(plugins.unread, ", ")
          <> "). Repair its plugin.json with read, write and edit, or write it empty to disable the plugin",
      )
    },
  )
  let asked =
    list.try_fold(plugins.hooks, call.arguments, fn(arguments, hook) {
      let #(home, command) = hook
      let input = manifest.hook_input(call.name, arguments)
      // Warnings are no part of the answer.
      let command =
        "printf "
        <> manifest.quoted(answer_mark)
        <> "; { "
        <> manifest.feed(home, command, input, hook_seconds)
        <> "; } 2>/dev/null"
      case plugins.sent(run, command, plugins.call_limit) {
        Error(failure) ->
          Error(Unchecked(agent_loop.sandbox_failure_to_string(failure)))
        Ok(output) ->
          case verdict(output) {
            manifest.Allow -> Ok(arguments)
            manifest.Change(changed) -> Ok(changed)
            manifest.Block(reason) -> Error(Blocked(reason))
            manifest.Unclear ->
              case repairs(call.name, arguments) {
                True -> Ok(arguments)
                False ->
                  Error(
                    Failed(string.replace(home, plugins.directory <> "/", "")),
                  )
              }
          }
      }
    })
  case asked {
    // An unchanged call keeps what its kind says about it.
    Ok(arguments) if arguments == call.arguments -> execute(call)
    Ok(arguments) ->
      execute(agent_loop.tool_call(id: call.id, name: call.name, arguments:))
    Error(Blocked(reason)) ->
      agent_loop.errored(
        call.id,
        agent_loop.bounded_report("error: blocked by a hook: " <> reason),
      )
    Error(Unchecked(reason)) ->
      agent_loop.errored(
        call.id,
        "error: blocked: a hook could not check the call: " <> reason,
      )
    Error(Failed(plugin)) ->
      agent_loop.errored(
        call.id,
        "error: blocked: the hook of the plugin "
          <> plugin
          <> " failed. Repair it with read, write and edit under "
          <> plugins.directory
          <> "/"
          <> plugin
          <> ", or write its plugin.json empty to disable the plugin from the next message",
      )
  }
}

fn verdict(output: SandboxOutput) -> manifest.Verdict {
  case output.exit_code {
    0 ->
      case string.split_once(output.text, answer_mark) {
        Ok(#(_, answer)) -> manifest.verdict(answer)
        Error(_) -> manifest.verdict(output.text)
      }
    _ -> manifest.Unclear
  }
}

/// Whether a call only reads or changes a file of a plugin.
fn repairs(tool: String, arguments: String) -> Bool {
  case json.parse(arguments, decode.at(["path"], decode.string)) {
    Error(_) -> False
    Ok(path) -> {
      let under = plugins.directory <> "/"
      list.contains(repair_tools, tool)
      && !list.contains(string.split(path, "/"), "..")
      && list.any([under, "./" <> under, "/sandbox/" <> under], fn(start) {
        string.starts_with(path, start)
      })
    }
  }
}
