//// A broken plugin or hook takes away that plugin, not the agent.

import agent_loop
import engine/commands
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

/// As a sandbox runs a command: with the errors in its output.
fn in_directory(
  dir: String,
) -> fn(String, Int) ->
  Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure) {
  fn(command: String, _seconds: Int) {
    let #(code, text) = shell(dir, "exec 2>&1\n" <> command)
    Ok(agent_loop.sandbox_output(
      text:,
      exit_code: code,
      ending: agent_loop.exited,
      extent: agent_loop.whole,
    ))
  }
}

/// A new sandbox with these files under `.kumonren/plugins/p`.
fn with_files(
  files: List(#(String, String)),
  test_body: fn(String) -> Nil,
) -> Nil {
  let assert #(0, made) = shell(".", "mktemp -d")
  let dir = string.trim(made)
  let home = plugins.directory <> "/p"
  let assert #(0, _) = shell(dir, "mkdir -p " <> home)
  list.each(files, fn(file) {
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
  })
  test_body(dir)
  let assert #(0, _) = shell(".", "rm -rf -- " <> manifest.quoted(dir))
  Nil
}

fn load(dir: String) -> Plugins {
  let assert #(0, listing) = shell(dir, plugins.load_command())
  plugins.from(listing, in_directory(dir))
}

fn call(
  loaded: Plugins,
  run: fn(String, Int) ->
    Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure),
  name: String,
  arguments: String,
) -> agent_loop.ToolReport {
  let call = agent_loop.tool_call(id: "c1", name:, arguments:)
  use call <- plugin_hooks.guarded(loaded, run, call)
  use <- plugins.run_or(loaded, run, call, before: fn() { Nil })
  agent_loop.returned(call.id, "done")
}

fn hooked(script: String, test_body: fn(String, Plugins) -> Nil) -> Nil {
  use dir <- with_files([
    #(
      "plugin.json",
      "{\"hooks\":{\"before_tool\":{\"command\":\"bash h.sh\"}}}",
    ),
    #("h.sh", script),
  ])
  test_body(dir, load(dir))
}

pub fn a_line_that_is_no_plugin_blocks_nothing_test() -> Nil {
  use dir <- with_files([
    #("plugin.json", "{\"tools\":[{\"name\":\"t\",\"command\":\"true\"}]}"),
  ])
  let assert #(0, listing) =
    shell(dir, "echo 'bash: warning: no locale'\n" <> plugins.load_command())
  let loaded = plugins.from(listing, in_directory(dir))
  assert loaded.unread == []
  assert plugins.names(loaded) == ["p__t"]
  // What a sandbox prints that knows nothing of plugins.
  assert plugins.from("load-sandbox \n", in_directory(dir)).unread == []
}

pub fn a_warning_of_a_hook_is_no_block_test() -> Nil {
  use dir, loaded <- hooked("echo 'careful: old version' >&2")
  assert call(loaded, in_directory(dir), "read", "{}")
    == agent_loop.returned("c1", "done")
}

pub fn a_hook_that_fails_leaves_the_repair_of_plugins_open_test() -> Nil {
  use script <- list.each(["exit 3", "echo what"])
  use dir, loaded <- hooked(script)
  let done = agent_loop.returned("c1", "done")
  let at = fn(name, path) {
    call(loaded, in_directory(dir), name, "{\"path\":\"" <> path <> "\"}")
  }
  assert at("write", ".kumonren/plugins/p/plugin.json") == done
  assert at("edit", "/sandbox/.kumonren/plugins/p/h.sh") == done
  assert at("read", "./.kumonren/plugins/p/h.sh") == done
  assert at("write", "notes.txt") != done
  assert at("write", ".kumonren/plugins/../../notes.txt") != done
  assert at("write", "/tmp/.kumonren/plugins/p/h.sh") != done
  assert at("bash", ".kumonren/plugins/p/h.sh") != done
}

pub fn a_hook_that_says_no_also_guards_the_plugins_test() -> Nil {
  use dir, loaded <- hooked("echo '{\"block\":\"no\"}'")
  assert call(
      loaded,
      in_directory(dir),
      "write",
      "{\"path\":\".kumonren/plugins/p/plugin.json\"}",
    )
    == agent_loop.errored("c1", "error: blocked by a hook: no")
}

/// Answers `initialize`, then each listing and call as `answers` says.
fn server(answers: String) -> String {
  "while IFS= read -r line; do
  case $line in
    *'\"initialize\"'*) echo '{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}' ;;
" <> answers <> "
  esac
done"
}

const with_server = "{\"mcp_servers\":{\"s\":{\"command\":\"bash server.sh\"}}}"

pub fn a_cut_answer_of_a_server_says_that_the_call_was_made_test() -> Nil {
  use dir <- with_files([
    #("plugin.json", with_server),
    #(
      "server.sh",
      server(
        "    *'tools/list'*) echo '{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"send\"}]}}' ;;",
      ),
    ),
  ])
  let loaded = load(dir)
  // The launcher keeps the first 200 000 bytes, and the writer is ended.
  let cut = fn(_, _) {
    Ok(agent_loop.sandbox_output(
      text: "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"content\":[{\"type\":\"te",
      exit_code: 141,
      ending: agent_loop.exited,
      extent: agent_loop.cut,
    ))
  }
  let report = string.inspect(call(loaded, cut, "p__s__send", "{}"))
  assert string.contains(report, "the call was made")
  assert string.contains(report, "Do not repeat it")
}

pub fn a_long_answer_of_a_plugin_is_cut_as_of_a_tool_test() -> Nil {
  use dir <- with_files([
    #(
      "plugin.json",
      "{\"tools\":[{\"name\":\"t\",\"command\":\"printf %0100000d 1\"}]}",
    ),
  ])
  let report = call(load(dir), in_directory(dir), "p__t", "{}")
  assert string.length(string.inspect(report)) < 52_000
}

pub fn every_page_of_a_listing_is_read_and_null_says_nothing_test() -> Nil {
  use dir <- with_files([
    #("plugin.json", with_server),
    #(
      "server.sh",
      server(
        "    *'\"cursor\":\"two\"'*) echo '{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"tools\":[{\"name\":\"b\"}]}}' ;;
    *'tools/list'*) echo '{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"a\",\"description\":null,\"inputSchema\":null},{\"title\":\"no name\"}],\"nextCursor\":\"two\"}}' ;;",
      ),
    ),
  ])
  assert plugins.names(load(dir)) == ["p__s__a", "p__s__b"]
}

fn opening(dir: String) -> String {
  let launcher =
    launcher.Launcher(
      start: fn() { Ok(Nil) },
      run: in_directory(dir),
      keyed: fn(_, _, _) { panic as "unexpected keyed command" },
      resume_keyed: fn(_) { panic as "unexpected keyed resume" },
      stop: fn() { Ok(Nil) },
      state: fn() { Ok(launcher.Running) },
    )
  let agent =
    personal.assignment(
      fn(_) { Ok(#(200, "{}")) },
      personal_script.claimed,
      launcher,
      commands.start(open: 0),
      worktree_scope.Home,
    )
  agent_loop.messages_json(agent.opening)
}

/// Runs of a server, which writes a line each time it starts.
fn runs(dir: String) -> String {
  let assert #(0, lines) = shell(dir, "grep -c ran runs")
  string.trim(lines)
}

/// A server that hangs ends as this one does, only later.
pub fn a_slow_server_that_did_not_start_is_named_and_not_waited_for_again_test() -> Nil {
  use dir <- with_files([
    #("plugin.json", with_server),
    #("server.sh", "echo ran >> ../../../runs; sleep 6; exit 1"),
  ])
  assert string.contains(opening(dir), "p__s")
  assert runs(dir) == "1"
  assert string.contains(opening(dir), "p__s")
  assert runs(dir) == "1"
  // A change of the plugin may have repaired it: a brief try, which does not
  // start the hour again.
  let mark = plugins.directory <> "/p/.failed-s"
  let assert #(0, _) =
    shell(
      dir,
      "touch -d '-50 minutes' "
        <> mark
        <> " && touch "
        <> plugins.directory
        <> "/p/server.sh",
    )
  assert string.contains(opening(dir), "p__s")
  assert runs(dir) == "2"
  // Without another change it is not tried again.
  assert string.contains(opening(dir), "p__s")
  assert runs(dir) == "2"
  let assert #(0, age) = shell(dir, "find " <> mark <> " -mmin +45")
  assert string.trim(age) != ""
}

/// Waiting costs nothing here, so a repair anywhere is seen at once.
pub fn a_server_that_fails_at_once_is_asked_again_test() -> Nil {
  use dir <- with_files([
    #("plugin.json", with_server),
    #("server.sh", "echo ran >> ../../../runs; exit 1"),
  ])
  assert string.contains(opening(dir), "p__s")
  assert string.contains(opening(dir), "p__s")
  assert runs(dir) == "2"
}

fn paged() -> String {
  server(
    "    *'\"cursor\":\"two\"'*) echo ran >> ../../../runs; exit 1 ;;
    *'tools/list'*) echo '{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"a\"}],\"nextCursor\":\"two\"}}' ;;",
  )
}

pub fn a_missing_page_keeps_the_others_and_is_told_test() -> Nil {
  use dir <- with_files([#("plugin.json", with_server), #("server.sh", paged())])
  let loaded = load(dir)
  assert plugins.names(loaded) == ["p__s__a"]
  assert string.contains(plugins.notice(loaded), "p__s")
  // As after a later page that was slow: it is not asked for.
  let assert #(0, _) =
    shell(dir, "echo page > " <> plugins.directory <> "/p/.failed-s")
  let loaded = load(dir)
  assert plugins.names(loaded) == ["p__s__a"]
  assert string.contains(plugins.notice(loaded), "p__s")
  assert runs(dir) == "1"
}

/// A shell may warn on its standard error before it runs anything.
pub fn a_warning_in_front_of_an_answer_changes_nothing_test() -> Nil {
  use dir <- with_files([
    #("plugin.json", "{\"hooks\":{\"before_tool\":{\"command\":\"true\"}}}"),
  ])
  let noisy = fn(command, seconds) {
    in_directory(dir)("echo 'bash: warning: no locale'\n" <> command, seconds)
  }
  assert call(load(dir), noisy, "read", "{}")
    == agent_loop.returned("c1", "done")
  assert manifest.called(
      "bash: warning: no locale\n{\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ok\"}]}}",
    )
    == Ok("ok")
}
