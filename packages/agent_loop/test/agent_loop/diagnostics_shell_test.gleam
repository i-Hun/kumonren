//// The errors of an edit, from the real language servers in a real shell.
//// Needs bash, jq and `npm ci` in deploy/sandbox/lsp.

import agent_loop/edits
import agent_loop/real_shell
import gleam/int
import gleam/list
import gleam/string

/// Where `npm ci` puts the servers of the sandbox image.
const installed = "PATH=\"$(cd \"$KUMONREN_LSP\" && pwd):$PATH\""

fn write(directory: String, path: String, content: String) -> String {
  edits.tool(directory, installed, "write", [
    #("path", path),
    #("content", content),
  ])
}

fn edit(directory: String, path: String, old: String, new: String) -> String {
  edits.tool(directory, installed, "edit", [
    #("path", path),
    #("old_text", old),
    #("new_text", new),
  ])
}

pub fn python_tells_only_what_the_edit_introduced_test() -> Nil {
  use directory <- real_shell.in_directory
  let new = write(directory, "a.py", "print(missing)\nvalue = 1\n")
  assert string.contains(edits.errors(new), "line 1, column 7: \"missing\"")
  // The old error moves a line down and stays untold.
  let harmless = edit(directory, "a.py", "value = 1", "other = 2\nvalue = 1")
  assert !string.contains(harmless, "introduced")
  let broken = edit(directory, "a.py", "value = 1", "value: int = \"s\"")
  assert string.starts_with(edits.errors(broken), "line 3, column 14: ")
  assert !string.contains(broken, "missing")
  // The same error once more is new.
  let twice = edit(directory, "a.py", "other = 2", "print(missing)")
  assert string.starts_with(edits.errors(twice), "line ")
  assert string.contains(edits.errors(twice), "\"missing\"")
  assert !string.contains(edits.errors(twice), "\n")
}

pub fn typescript_tells_only_what_the_edit_introduced_test() -> Nil {
  use directory <- real_shell.in_directory
  let source = "const a: number = \"old\";\nconst b = 1;\n"
  let new = write(directory, "a.ts", source)
  assert string.contains(edits.errors(new), "line 1, column 7: Type 'string'")
  let harmless = edit(directory, "a.ts", "const b = 1;", "\nconst b = 2;")
  assert !string.contains(harmless, "introduced")
  let broken = edit(directory, "a.ts", "const b = 2;", "const b = missing;")
  assert edits.errors(broken)
    == "line 3, column 11: Cannot find name 'missing'."
}

/// Seconds since 1970.
fn now() -> Int {
  let assert Ok(seconds) =
    real_shell.shell(".", "date +%s", 10).text |> string.trim |> int.parse
  seconds
}

/// A server pushes nothing when a change leaves a file as clean as it was:
/// waiting for that would take the whole time of the server.
pub fn a_clean_typescript_edit_does_not_wait_for_the_limit_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ = write(directory, "a.ts", "const b = 1;\nexport { b };\n")
  let started = now()
  let report = edit(directory, "a.ts", "const b = 1;", "const b = 2;")
  assert !string.contains(report, "introduced")
  assert now() - started < 15
}

pub fn javascript_tells_a_syntax_error_test() -> Nil {
  use directory <- real_shell.in_directory
  let new = write(directory, "a.mjs", "const a = ;\n")
  assert string.starts_with(edits.errors(new), "line 1, column 11: ")
}

pub fn the_nearest_project_and_a_strange_name_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ = write(directory, "p/tsconfig.json", "{\"compilerOptions\": {}}")
  let path = "p/дом (1) it's/-a b.py"
  let new = write(directory, path, "print(missing)\n")
  assert string.contains(edits.errors(new), "\"missing\"")
  let typed = write(directory, "p/[id] @x.ts", "const a: number = \"s\";\n")
  assert string.contains(edits.errors(typed), "Type 'string'")
}

/// The packages of a project are in its own environment, which may belong to a
/// directory above. A name that no environment has stays an error.
pub fn python_finds_packages_of_the_environment_of_the_project_test() -> Nil {
  use name <- list.each([".venv", "venv"])
  use directory <- real_shell.in_directory
  let made =
    real_shell.shell(
      directory,
      "python3 -m venv --without-pip '"
        <> name
        <> "' && echo 'def hello() -> int: ...' > \"$(echo "
        <> name
        <> "/lib/python3*/site-packages)/only_here.py\"
mkdir -p member/src && touch member/pyproject.toml",
      60,
    )
  assert made.exit_code == 0
  let source = "import only_here\nimport nowhere\nonly_here.hello()\n"
  let report = write(directory, "member/src/a.py", source)
  assert string.contains(edits.errors(report), "\"nowhere\"")
  assert !string.contains(report, "only_here")
}

/// The report of a write when `PATH` holds this in the place of the server.
fn with_stand_in(directory: String, script: String) -> String {
  let made =
    real_shell.shell(
      directory,
      "mkdir bin && printf '#!/bin/sh\\n%s\\n' '"
        <> script
        <> "' > bin/pyright-langserver && chmod +x bin/pyright-langserver",
      10,
    )
  assert made.exit_code == 0
  edits.tool(directory, "PATH=\"$PWD/bin:$PATH\"", "write", [
    #("path", "a.py"),
    #("content", "print(missing)\n"),
  ])
}

const plain = "wrote 15 bytes to a.py"

pub fn a_missing_server_leaves_the_report_as_it_was_test() -> Nil {
  use directory <- real_shell.in_directory
  let report =
    edits.tool(directory, "PATH=/usr/bin:/bin", "write", [
      #("path", "a.py"),
      #("content", "print(missing)\n"),
    ])
  assert report == plain
}

pub fn a_server_that_crashes_leaves_the_report_as_it_was_test() -> Nil {
  use directory <- real_shell.in_directory
  assert with_stand_in(directory, "echo broken >&2; exit 3") == plain
}

/// The first edit waits for the limit. The next ones of the same project do not,
/// until the server gets another chance later.
pub fn a_server_that_never_answers_is_waited_for_once_test() -> Nil {
  use directory <- real_shell.in_directory
  let hanging = "#!/bin/bash\necho >> starts\nexec sleep 100\n"
  let path = edits.stand_in(directory, "pyright-langserver", hanging)
  let write_with = fn(file) {
    edits.tool(directory, path, "write", [
      #("path", file),
      #("content", "print(missing)\n"),
    ])
  }
  assert write_with("a.py") == plain
  let started = now()
  assert write_with("a.py") == plain
  assert write_with("b.py") == "wrote 15 bytes to b.py"
  assert now() - started < 10
  assert edits.shell_says(directory, "wc -l < starts") == "1"
  // Another project is checked, and this one again after some time.
  let _ = edits.stand_in(directory, "pyright-langserver", late_server)
  assert edits.shell_says(directory, "mkdir p && touch p/pyproject.toml") == ""
  assert string.contains(write_with("p/a.py"), "introduced")
  let age =
    "touch -d '-1 hour' $(grep -lxF \"$(pwd -P)\" /tmp/kumonren-lsp.slow.*)"
  assert edits.shell_says(directory, age) == ""
  assert string.contains(write_with("c.py"), "introduced")
}

/// A server that has an error in the old text and one more in the new one. It
/// knows the old one only after some seconds. Before that it publishes an empty
/// list, as the first pass of a real server does.
const late_server =
  "#!/bin/bash
export LC_ALL=C
send() { printf 'Content-Length: %d\\r\\n\\r\\n%s' \"${#1}\" \"$1\"; }
reply() { send \"{\\\"jsonrpc\\\":\\\"2.0\\\",\\\"id\\\":$id,\\\"result\\\":$1}\"; }
publish() {
  send \"$(jq -nc --arg uri \"$uri\" --argjson list \"$1\" '{jsonrpc: \"2.0\",
    method: \"textDocument/publishDiagnostics\", params: {uri: $uri, diagnostics: $list}}')\"
}
errors() {
  jq -nc --arg texts \"$texts\" '$texts | split(\",\") | to_entries | map({
    range: {start: {line: .key, character: 0}}, severity: 1, code: 1, message: .value,
    start: {line: (.key + 1), offset: 1}, category: \"error\", text: .value})'
}
wait_once() { [ -n \"$waited\" ] || sleep 4; waited=yes; }
texts=old opened= waited=
while IFS= read -r line; do
  case \"$line\" in
    Content-Length:*) length=\"${line##* }\" length=\"${length%$'\\r'}\" ;;
    $'\\r')
      IFS= read -r -N \"$length\" message
      id=\"$(jq -c .id <<<\"$message\")\"
      case \"$(jq -r .method <<<\"$message\")\" in
        initialize) reply '{}' ;;
        textDocument/didOpen)
          uri=\"$(jq -r .params.textDocument.uri <<<\"$message\")\"
          [ -z \"$opened\" ] || texts=old,new
          opened=yes
          publish '[]'
          wait_once
          publish \"$(errors)\" ;;
        textDocument/didChange) texts=old,new; publish \"$(errors)\" ;;
        textDocument/didClose) publish '[]' ;;
        textDocument/diagnostic) reply \"{\\\"kind\\\":\\\"full\\\",\\\"items\\\":$(errors)}\" ;;
        workspace/executeCommand)
          case \"$(jq -r '.params.arguments[0]' <<<\"$message\")\" in
            semantic*) reply \"{\\\"success\\\":true,\\\"body\\\":$(errors)}\" ;;
            *) reply '{\"success\":true,\"body\":[]}' ;;
          esac ;;
      esac ;;
  esac
done
"

/// An error that the server finds late in the old text is not a new one.
fn late_old_error(server: String, file: String) -> Nil {
  use directory <- real_shell.in_directory
  let path = edits.stand_in(directory, server, late_server)
  let _ = edits.shell_says(directory, "echo old > " <> file)
  let report =
    edits.tool(directory, path, "edit", [
      #("path", file),
      #("old_text", "old"),
      #("new_text", "new"),
    ])
  assert edits.errors(report) == "line 2, column 1: new"
  assert edits.shell_says(directory, "ls /tmp/kumonren-lsp.before 2>/dev/null")
    == ""
}

pub fn a_late_typescript_check_of_the_old_text_is_waited_for_test() -> Nil {
  late_old_error("typescript-language-server", "a.ts")
}

pub fn a_late_python_check_of_the_old_text_is_waited_for_test() -> Nil {
  late_old_error("pyright-langserver", "a.py")
}

/// A server that runs out of memory aborts, and a core of it would be hundreds
/// of megabytes in the project.
pub fn a_server_that_aborts_leaves_no_core_and_no_files_test() -> Nil {
  use directory <- real_shell.in_directory
  let script =
    "#!/bin/bash
ulimit -c > limit
echo \"$TMPDIR\" > scratch
touch \"${TMPDIR:?}/left\"
kill -ABRT $$
"
  let path = edits.stand_in(directory, "pyright-langserver", script)
  let report =
    edits.tool(directory, "ulimit -c unlimited\n" <> path, "write", [
      #("path", "a.py"),
      #("content", "print(missing)\n"),
    ])
  assert report == plain
  assert edits.shell_says(directory, "cat limit") == "0"
  assert edits.shell_says(directory, "ls -d core* 2>/dev/null") == ""
  assert edits.shell_says(directory, "ls -d \"$(cat scratch)\" 2>/dev/null")
    == ""
}

/// Unquoted, the name of the temporary directory would fall apart at the space,
/// and the cleanup would remove `a`, which belongs to somebody else.
pub fn a_space_in_tmpdir_costs_nobody_a_directory_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ = edits.shell_says(directory, "mkdir a 'a b' && echo kept > a/file")
  let script =
    "#!/bin/bash
echo \"$TMPDIR\" > scratch
"
  let path = edits.stand_in(directory, "pyright-langserver", script)
  let report =
    edits.tool(directory, "export TMPDIR=\"$PWD/a b\"\n" <> path, "write", [
      #("path", "a.py"),
      #("content", "print(missing)\n"),
    ])
  assert report == plain
  assert edits.shell_says(directory, "grep -c '/a b/' scratch") == "1"
  assert edits.shell_says(directory, "cat a/file") == "kept"
  assert edits.shell_says(directory, "ls -A 'a b'") == ""
}

/// Without the errors of the old text every error would look new.
pub fn an_old_text_that_was_not_checked_tells_nothing_test() -> Nil {
  use directory <- real_shell.in_directory
  let refusing =
    string.replace(
      late_server,
      "semantic*) ",
      "semantic*) [ -n \"$refused\" ] || { refused=yes; reply '{\"success\":false}'; continue; }; ",
    )
  let path = edits.stand_in(directory, "typescript-language-server", refusing)
  let _ = edits.shell_says(directory, "echo old > a.ts")
  let report =
    edits.tool(directory, path, "edit", [
      #("path", "a.ts"),
      #("old_text", "old"),
      #("new_text", "new"),
    ])
  assert !string.contains(report, "introduced")
}
