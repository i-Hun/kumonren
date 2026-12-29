//// The plugins of a person's sandbox: tools of their commands and
//// MCP servers, and hooks before every call (`plugin_hooks`). All of them run
//// in the sandbox.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnTool,
}
import engine/commands.{type Commands}
import engine/hub_client.{type Turn}
import engine/launcher.{type Launcher}
import engine/plugin_manifest.{type Manifest} as manifest
import engine/sandbox
import gleam/bit_array
import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import logging

/// Under the working directory of the sandbox, one directory for each plugin.
pub const directory = ".kumonren/plugins"

const load_seconds = 30

const list_seconds = "20"

const call_seconds = "60"

/// Kills of `timeout` come before the launcher gives up.
pub const call_limit = 75

const most_plugins = "10"

const most_tools = 64

const most_servers = 4

const description_characters = 4000

const manifest_bytes = "16384"

/// A sandbox takes no longer command.
const command_bytes = 100_000

pub type Plugins {
  Plugins(
    tools: List(Tool),
    /// Directory and command of each hook, in the order of the plugin names.
    hooks: List(#(String, String)),
    /// Plugins that could not be read, and so may hold a hook.
    unread: List(String),
    /// MCP servers that did not give all their tools, as `plugin__server`.
    silent: List(String),
  )
}

/// In front of each line of `load_command` that names a plugin. Anything else
/// that a sandbox prints is no plugin.
const listing_mark = "kumonren-plugin "

pub type Tool {
  Tool(name: String, directory: String, offered: TurnTool, served: Served)
}

pub type Served {
  Command(command: String)
  Server(command: String, tool: String)
}

pub const none = Plugins(tools: [], hooks: [], unread: [], silent: [])

pub type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

pub fn load_command() -> String {
  // An empty file is no plugin: `write` can disable what it cannot delete.
  "n=0; for f in "
  <> directory
  <> "/*/plugin.json; do [ -f \"$f\" ] || continue; grep -q '[^[:space:]]' \"$f\" 2>/dev/null; [ $? -eq 1 ] && continue; n=$((n+1)); d=${f%/plugin.json}; printf '"
  <> listing_mark
  <> "%s ' \"${d##*/}\"; [ $n -le "
  <> most_plugins
  <> " ] && head -c "
  <> manifest_bytes
  <> " \"$f\" 2>/dev/null | base64 | tr -d '\\n'; echo; done"
}

/// Only the home that is kept between turns holds plugins. A sandbox that cannot
/// be read gives none, so that the tools of the hub work without it.
pub fn load(turn: Turn, launcher: Launcher, door: Commands) -> Plugins {
  case turn.sandbox {
    Some(hub_client.Sandbox(home: hub_client.Kept, ..)) -> {
      let command = load_command()
      case sandbox.look(launcher, door, command, load_seconds) {
        Ok(output) if output.exit_code == 0 -> {
          let run = fn(command, seconds) {
            sandbox.run(launcher, door, command, seconds)
          }
          from(output.text, run)
        }
        _ -> none
      }
    }
    Some(hub_client.Sandbox(home: hub_client.OneTurn, ..))
    | Some(hub_client.Sandbox(home: hub_client.MainBusy, ..))
    | Some(hub_client.Sandbox(home: hub_client.TaskDisk, ..))
    | None -> none
  }
}

/// The plugins of what `load_command` printed; `run` asks their MCP servers.
pub fn from(listing: String, run: Run) -> Plugins {
  let #(found, unread) =
    string.split(listing, "\n")
    |> list.filter_map(entry)
    |> list.map(fn(line) {
      let #(name, encoded) = line
      let read =
        bit_array.base64_decode(encoded)
        |> result.try(bit_array.to_string)
        |> result.replace_error(manifest.Unreadable)
        |> result.try(manifest.read)
      case manifest.is_name(name), read {
        True, Ok(read) -> Ok(#(name, read))
        _, _ -> {
          logging.log(logging.Warning, "a plugin of a sandbox is not readable")
          Error(name)
        }
      }
    })
    |> result.partition
  // `partition` gives both lists backwards.
  let found = list.reverse(found)
  let unread = list.reverse(unread)
  let asked = list.map(found, fn(plugin) { tools_of(plugin.0, plugin.1, run) })
  let tools =
    list.flat_map(asked, fn(plugin) { plugin.0 })
    |> distinct
    |> list.take(most_tools)
  let silent = list.flat_map(asked, fn(plugin) { plugin.1 })
  let hooks =
    list.filter_map(found, fn(plugin) {
      case { plugin.1 }.before_tool {
        Some(command) -> Ok(#(directory <> "/" <> plugin.0, command))
        None -> Error(Nil)
      }
    })
  Plugins(tools:, hooks:, unread:, silent:)
}

/// The name and the manifest, in base64, of a line that names a plugin. A name
/// may hold spaces, the manifest holds none.
fn entry(line: String) -> Result(#(String, String), manifest.Unreadable) {
  use #(_, rest) <- result.try(
    string.split_once(line, listing_mark)
    |> result.replace_error(manifest.Unreadable),
  )
  case list.reverse(string.split(rest, " ")) {
    [encoded, ..name] -> Ok(#(string.join(list.reverse(name), " "), encoded))
    [] -> Error(manifest.Unreadable)
  }
}

/// What the model is told about tools that it would look for in vain.
pub fn notice(plugins: Plugins) -> String {
  case plugins.silent {
    [] -> ""
    silent ->
      "\n\nThese MCP servers of the plugins did not answer in full, so tools of theirs are missing: "
      <> string.join(silent, ", ")
      <> ". A change of a file of the plugin has a server asked again. Say so if the task needs one."
  }
}

/// A model takes no two tools of one name, so the first one stays.
fn distinct(tools: List(Tool)) -> List(Tool) {
  list.fold(tools, [], fn(kept: List(Tool), tool) {
    case list.any(kept, fn(other) { other.name == tool.name }) {
      True -> kept
      False -> [tool, ..kept]
    }
  })
  |> list.reverse
}

/// The tools of a plugin, and its servers that did not give all of theirs.
fn tools_of(
  plugin: String,
  read: Manifest,
  run: Run,
) -> #(List(Tool), List(String)) {
  let home = directory <> "/" <> plugin
  let own =
    list.filter_map(read.tools, fn(tool) {
      named(
        [plugin, tool.name],
        home,
        tool.description,
        tool.parameters,
        Command(tool.command),
      )
    })
  let answers =
    list.take(read.servers, most_servers)
    // A server with another name could offer no tool.
    |> list.filter(fn(server) { manifest.is_name(server.0) })
    |> list.map(fn(server) {
      let #(name, command) = server
      let #(tools, extent) = offered_by(plugin, home, name, command, run)
      case extent {
        All -> #(tools, Error(Nil))
        Missing -> {
          logging.log(
            logging.Warning,
            "an MCP server of a plugin did not answer in full",
          )
          #(tools, Ok(plugin <> "__" <> name))
        }
      }
    })
  #(
    list.append(own, list.flat_map(answers, fn(answer) { answer.0 })),
    list.filter_map(answers, fn(answer) { answer.1 }),
  )
}

/// Whether a listing gave every tool of its server.
type Listing {
  All
  Missing
}

fn offered_by(
  plugin: String,
  home: String,
  server: String,
  command: String,
  run: Run,
) -> #(List(Tool), Listing) {
  let asked =
    run(manifest.listing(home, server, command, list_seconds), call_limit)
  let #(text, extent) = case asked {
    Ok(output) ->
      case output.extent == agent_loop.cut, output.exit_code {
        True, _ -> #(output.text, Missing)
        False, 0 -> #(output.text, All)
        False, code if code == manifest.incomplete -> #(output.text, Missing)
        False, _ -> #("", Missing)
      }
    Error(_) -> #("", Missing)
  }
  case manifest.listed(text) {
    Error(manifest.Unreadable) -> #([], Missing)
    Ok(listed) -> #(
      list.filter_map(listed, fn(tool) {
        named(
          [plugin, server, tool.name],
          home,
          tool.description,
          tool.parameters,
          Server(command, tool.name),
        )
      }),
      extent,
    )
  }
}

fn named(
  parts: List(String),
  home: String,
  description: String,
  parameters: Json,
  served: Served,
) -> Result(Tool, manifest.Unreadable) {
  let name = string.join(parts, "__")
  use <- bool.guard(
    !list.all(parts, manifest.is_name)
      || string.length(name) > 64
      || !string.starts_with(json.to_string(parameters), "{"),
    Error(manifest.Unreadable),
  )
  let description = string.slice(description, 0, description_characters)
  let offered = agent_loop.exclusive_tool(name, description, parameters)
  Ok(Tool(name:, directory: home, offered:, served:))
}

pub fn offered(plugins: Plugins) -> List(TurnTool) {
  list.map(plugins.tools, fn(tool) { tool.offered })
}

pub fn names(plugins: Plugins) -> List(String) {
  list.map(plugins.tools, fn(tool) { tool.name })
}

/// Runs a call of a plugin's tool, and leaves any other to the agent. `before`
/// runs ahead of it, because the program may change files.
pub fn run_or(
  plugins: Plugins,
  run: Run,
  call: ToolCall,
  before before: fn() -> Nil,
  otherwise otherwise: fn() -> ToolReport,
) -> ToolReport {
  case list.find(plugins.tools, fn(tool) { tool.name == call.name }) {
    Error(Nil) -> otherwise()
    Ok(tool) -> {
      before()
      case tool.served {
        Command(command) -> {
          let input =
            manifest.feed(tool.directory, command, call.arguments, call_seconds)
          case sent(run, input, call_limit) {
            Ok(output) if output.exit_code == 0 -> returned(call.id, output.text)
            outcome -> errored(call.id, problem(outcome))
          }
        }
        Server(command, name) ->
          case manifest.call_request(name, call.arguments) {
            Error(manifest.Unreadable) ->
              agent_loop.errored(call.id, "error: invalid arguments")
            Ok(request) -> {
              let asked =
                manifest.ask(tool.directory, command, request, call_seconds)
              case sent(run, asked, call_limit) {
                // Only the answer is printed, so it was there to be cut.
                Ok(output) if output.extent == agent_loop.cut ->
                  agent_loop.errored(
                    call.id,
                    "error: the call was made, but its answer is too long to be read, so whether it succeeded is not known. Do not repeat it if it changes something; to read, ask for less",
                  )
                Ok(output) if output.exit_code == 0 ->
                  case manifest.called(output.text) {
                    Ok(text) -> returned(call.id, text)
                    Error(manifest.CallError(text)) ->
                      errored(call.id, "error: " <> text)
                  }
                // The server got the request and did not answer it.
                Ok(output) if output.exit_code == 92 ->
                  agent_loop.errored(
                    call.id,
                    "error: the server gave no answer: the call may have run, check before you repeat it",
                  )
                outcome -> errored(call.id, problem(outcome))
              }
            }
          }
      }
    }
  }
}

/// A plugin says as much as a base tool may, no more.
fn returned(call_id: String, content: String) -> ToolReport {
  agent_loop.returned(call_id, agent_loop.bounded_report(content))
}

fn errored(call_id: String, message: String) -> ToolReport {
  agent_loop.errored(call_id, agent_loop.bounded_report(message))
}

/// Runs a command of a plugin, if it is not too long for a sandbox.
pub fn sent(
  run: Run,
  command: String,
  seconds: Int,
) -> Result(SandboxOutput, SandboxFailure) {
  case bit_array.byte_size(<<command:utf8>>) > command_bytes {
    True ->
      Error(agent_loop.sandbox_refused("the arguments are too long for a call"))
    False -> run(command, seconds)
  }
}

fn problem(outcome: Result(SandboxOutput, SandboxFailure)) -> String {
  case outcome {
    Ok(output) -> "error: the program of the plugin failed\n" <> output.text
    Error(failure) -> agent_loop.sandbox_failure_to_string(failure)
  }
}
