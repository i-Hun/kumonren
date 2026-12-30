import agent_loop
import engine/commands
import engine/hub_client
import engine/launcher
import engine/personal
import engine/personal_script
import engine/plugin_hooks
import engine/plugin_manifest as manifest
import engine/plugins.{type Plugins}
import engine/worktree_scope
import gleam/list
import gleam/string
import shellout

fn shell(dir: String, command: String) -> #(Int, String) {
  case shellout.command("bash", ["-c", command], in: dir, opt: []) {
    Ok(text) -> #(0, text)
    Error(problem) -> problem
  }
}

/// The commands of the engine run in this directory, as in a sandbox.
fn in_directory(
  dir: String,
) -> fn(String, Int) ->
  Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure) {
  fn(command: String, _seconds: Int) {
    let #(code, text) = shell(dir, command)
    Ok(agent_loop.sandbox_output(
      text:,
      exit_code: code,
      ending: agent_loop.exited,
      extent: agent_loop.whole,
    ))
  }
}

const server =
  "while IFS= read -r line; do
  case $line in
    *'\"initialize\"'*) echo starting; echo '{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}' ;;
    *'tools/list'*) echo '{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"echo\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"word\":{\"type\":\"string\"}}}}]}}' ;;
    *'tools/call'*) word=${line#*'\"word\":\"'}; printf '{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"%s\"}]}}\\n' \"${word%%'\"'*}\" ;;
  esac
done"

const hook =
  "read -r input
case $input in
  *forbidden*) echo '{\"block\":\"not this word\"}' ;;
  *rewrite*) echo '{\"arguments\":{\"word\":\"changed\"}}' ;;
  *broken*) exit 3 ;;
esac"

const plugin =
  "{\"tools\":[{\"name\":\"greet\",\"command\":\"printf 'hello '; cat\"}],
\"mcp_servers\":{\"words\":{\"command\":\"bash server.sh\"}},
\"hooks\":{\"before_tool\":{\"command\":\"bash hook.sh\"}}}"

/// A sandbox with one plugin: a command tool, an MCP server and a hook. The
/// files appear in a sandbox that is already there: no image is built.
fn with_plugin(test_body: fn(String, Plugins) -> Nil) -> Nil {
  let assert #(0, made) = shell(".", "mktemp -d")
  let dir = string.trim(made)
  let home = plugins.directory <> "/notes"
  let assert #(0, _) = shell(dir, "mkdir -p " <> home)
  list.each(
    [#("server.sh", server), #("hook.sh", hook), #("plugin.json", plugin)],
    fn(file) {
      let assert #(0, _) =
        shell(
          dir,
          "printf %s "
            <> manifest.quoted(file.1)
            <> " > "
            <> home
            <> "/"
            <> file.0,
        )
    },
  )
  let assert #(0, listing) = shell(dir, plugins.load_command())
  test_body(dir, plugins.from(listing, in_directory(dir)))
  let assert #(0, _) = shell(".", "rm -rf -- " <> manifest.quoted(dir))
  Nil
}

fn call(
  dir: String,
  loaded: Plugins,
  name: String,
  arguments: String,
) -> agent_loop.ToolReport {
  let run = in_directory(dir)
  let call = agent_loop.tool_call(id: "c1", name:, arguments:)
  use call <- plugin_hooks.guarded(loaded, run, call)
  use <- plugins.run_or(loaded, run, call, before: fn() { Nil })
  agent_loop.returned(call.id, "other: " <> call.arguments)
}

pub fn a_plugin_adds_the_tools_of_its_command_and_of_its_mcp_server_test() -> Nil {
  use dir, loaded <- with_plugin
  assert plugins.names(loaded) == ["notes__greet", "notes__words__echo"]
  assert string.contains(
    agent_loop.tools_json(plugins.offered(loaded)),
    "\"word\":{\"type\":\"string\"}",
  )
  assert call(dir, loaded, "notes__greet", "{\"name\":\"a'b\"}")
    == agent_loop.returned("c1", "hello {\"name\":\"a'b\"}")
  assert call(dir, loaded, "notes__words__echo", "{\"word\":\"tree\"}")
    == agent_loop.returned("c1", "tree")
}

pub fn a_hook_blocks_or_changes_a_call_of_any_tool_test() -> Nil {
  use dir, loaded <- with_plugin
  assert call(dir, loaded, "send", "{\"word\":\"forbidden\"}")
    == agent_loop.errored("c1", "error: blocked by a hook: not this word")
  assert call(dir, loaded, "notes__words__echo", "{\"word\":\"rewrite\"}")
    == agent_loop.returned("c1", "changed")
  assert call(dir, loaded, "read", "{\"word\":\"rewrite\"}")
    == agent_loop.returned("c1", "other: {\"word\":\"changed\"}")
  assert string.contains(
    string.inspect(call(dir, loaded, "read", "{\"word\":\"broken\"}")),
    "the hook of the plugin notes failed",
  )
  assert call(dir, loaded, "read", "{}")
    == agent_loop.returned("c1", "other: {}")
}

pub fn a_server_that_does_not_answer_gives_no_tools_test() -> Nil {
  let silent = fn(_, _) {
    Ok(agent_loop.sandbox_output(
      text: "",
      exit_code: 91,
      ending: agent_loop.exited,
      extent: agent_loop.whole,
    ))
  }
  // {"mcp_servers":{"s":{"command":"x"}}}
  let loaded =
    plugins.from(
      "kumonren-plugin p eyJtY3Bfc2VydmVycyI6eyJzIjp7ImNvbW1hbmQiOiJ4In19fQ==\nkumonren-plugin bad !!\n",
      silent,
    )
  assert loaded.tools == []
  assert loaded.unread == ["bad"]
}

pub fn a_plugin_that_cannot_be_read_blocks_all_but_its_repair_test() -> Nil {
  let loaded =
    plugins.from(
      "kumonren-plugin typo eyI=\nkumonren-plugin eleventh \n",
      in_directory("."),
    )
  assert loaded.unread == ["typo", "eleventh"]
  assert call(".", loaded, "bash", "{}")
    != agent_loop.returned("c1", "other: {}")
  assert call(".", loaded, "edit", "{}")
    == agent_loop.returned("c1", "other: {}")
}

/// A bad directory name and an eleventh plugin have no other repair.
pub fn an_empty_manifest_disables_its_plugin_test() -> Nil {
  let assert #(0, made) = shell(".", "mktemp -d")
  let dir = string.trim(made)
  let at = plugins.directory <> "/my.plugin"
  let assert #(0, _) =
    shell(dir, "mkdir -p " <> at <> " && echo '{}' > " <> at <> "/plugin.json")
  let listed = fn() {
    let assert #(0, listing) = shell(dir, plugins.load_command())
    plugins.from(listing, in_directory(dir)).unread
  }
  assert listed() == ["my.plugin"]
  let assert #(0, _) = shell(dir, "echo > " <> at <> "/plugin.json")
  assert listed() == []
  let assert #(0, _) = shell(".", "rm -rf -- " <> manifest.quoted(dir))
  Nil
}

/// A model request with two tools of one name is refused as a whole.
pub fn tools_of_one_name_are_offered_once_test() -> Nil {
  // {"tools":[{"name":"b__c","command":"x"},{"name":"b__c","command":"y"}]}
  let first =
    "eyJ0b29scyI6W3sibmFtZSI6ImJfX2MiLCJjb21tYW5kIjoieCJ9LHsibmFtZSI6ImJfX2MiLCJjb21tYW5kIjoieSJ9XX0="
  // {"tools":[{"name":"c","command":"z"}]}
  let second = "eyJ0b29scyI6W3sibmFtZSI6ImMiLCJjb21tYW5kIjoieiJ9XX0="
  let loaded =
    plugins.from(
      "kumonren-plugin a "
        <> first
        <> "\nkumonren-plugin a__b "
        <> second
        <> "\n",
      in_directory("."),
    )
  assert plugins.names(loaded) == ["a__b__c"]
}

pub fn a_hook_answer_that_is_not_understood_blocks_test() -> Nil {
  assert manifest.verdict("") == manifest.Allow
  use output <- list.each(["ok", "{}", "{\"arguments\":\"text\"}"])
  assert manifest.verdict(output) == manifest.Unclear
}

/// `call_tools` and `run_script` make calls that no hook would see.
pub fn a_sandbox_with_a_hook_is_not_offered_tools_that_call_by_themselves_test() -> Nil {
  use #(listing, offered) <- list.each([
    // {"hooks":{"before_tool":{"command":"x"}}}
    #(
      "kumonren-plugin p eyJob29rcyI6eyJiZWZvcmVfdG9vbCI6eyJjb21tYW5kIjoieCJ9fX0=",
      False,
    ),
    #("", True),
  ])
  let launcher =
    launcher.Launcher(
      start: fn() { Ok(Nil) },
      run: fn(command, _) {
        Ok(agent_loop.sandbox_output(
          text: case command == plugins.load_command() {
            True -> listing
            False -> ""
          },
          exit_code: 0,
          ending: agent_loop.exited,
          extent: agent_loop.whole,
        ))
      },
      keyed: fn(_, _, _) { panic as "unexpected keyed command" },
      resume_keyed: fn(_) { panic as "unexpected keyed resume" },
      stop: fn() { Ok(Nil) },
      state: fn() { Ok(launcher.Running) },
    )
  let turn =
    hub_client.Turn(..personal_script.claimed, tools: [
      "call_tools",
      ..personal_script.claimed.tools
    ])
  let agent =
    personal.assignment(
      fn(_) { Ok(#(200, "{}")) },
      turn,
      launcher,
      commands.start(open: 0),
      worktree_scope.Home,
    )
  let tools = agent_loop.tools_json(agent.tools)
  assert string.contains(tools, "\"call_tools\"") == offered
  assert string.contains(tools, "\"run_script\"") == offered
}
