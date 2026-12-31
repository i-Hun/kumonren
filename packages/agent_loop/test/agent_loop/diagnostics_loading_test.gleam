//// The errors of an edit in Go, Rust and Java. The image has no server for
//// them, so programs stand for `gopls`, `rust-analyzer` and `jdtls`: they take
//// the arguments and options, and give the answers, that those servers do.
//// Every line with `bad` is an error for them. Needs bash and jq.

import agent_loop/edits
import agent_loop/real_shell
import gleam/list
import gleam/string

/// Reads messages and calls `on_request` with `method`, `id` and `message` set.
/// `text` is the document as the client sent it last.
const server =
  "#!/bin/bash
export LC_ALL=C
echo \"$PWD\" >> \"${0%/*}/roots\"
send() { printf 'Content-Length: %d\\r\\n\\r\\n%s' \"${#1}\" \"$1\"; }
reply() { send \"{\\\"jsonrpc\\\":\\\"2.0\\\",\\\"id\\\":$id,\\\"result\\\":$1}\"; }
refuse() { send \"{\\\"jsonrpc\\\":\\\"2.0\\\",\\\"id\\\":$id,\\\"error\\\":{\\\"code\\\":$1,\\\"message\\\":\\\"no\\\"}}\"; }
tell() { send \"{\\\"jsonrpc\\\":\\\"2.0\\\",\\\"method\\\":\\\"$1\\\",\\\"params\\\":$2}\"; }
asked() { jq -e \"$1\" <<<\"$message\" >/dev/null; }
found() {
  jq -nc --arg text \"$text\" '$text | split(\"\\n\") | to_entries | map(select(.value | contains(\"bad\")) | {
    range: {start: {line: .key, character: 4}}, severity: 1, code: \"E1\", message: (.value | sub(\"^ +\"; \"\"))},
    {range: {start: {line: .key, character: 0}}, severity: 2, message: \"a warning\"})'
}
serve() {
  local line length
  text=
  while IFS= read -r line; do
    case \"$line\" in
      Content-Length:*) length=\"${line##* }\" length=\"${length%$'\\r'}\" ;;
      $'\\r')
        IFS= read -r -N \"$length\" message
        id=\"$(jq -c .id <<<\"$message\")\" method=\"$(jq -r .method <<<\"$message\")\"
        case \"$method\" in
          textDocument/didOpen) text=\"$(jq -r .params.textDocument.text <<<\"$message\")\" ;;
          textDocument/didChange) text=\"$(jq -r '.params.contentChanges[0].text' <<<\"$message\")\" ;;
        esac
        on_message ;;
    esac
  done
}
"

/// Pulled diagnostics are an option, and the report names no kind.
const gopls =
  "[ $# = 0 ] || exit 2
on_message() {
  case \"$method\" in
    initialize)
      asked .params.initializationOptions.pullDiagnostics && pull=yes
      reply '{}' ;;
    textDocument/diagnostic)
      [ -n \"$pull\" ] && reply \"{\\\"kind\\\":\\\"\\\",\\\"items\\\":$(found)}\" || refuse -32601 ;;
  esac
}
serve
"

/// Before the project is loaded every file is clean for it. It says that it is
/// ready, begins to load only then, and cancels the first request after that.
const rust_analyzer =
  "[ $# = 0 ] || exit 2
status() { tell experimental/serverStatus \"{\\\"health\\\":\\\"$1\\\",\\\"quiescent\\\":$2}\"; }
on_message() {
  case \"$method\" in
    initialize)
      asked '.params.capabilities.experimental.serverStatusNotification
        and .params.initializationOptions.checkOnSave == false' || exit 2
      reply '{}'
      status warning true ;;
    textDocument/didOpen) status ok false; loading=yes ;;
    textDocument/diagnostic)
      if [ -n \"$loading\" ]; then
        reply '{\"kind\":\"full\",\"items\":[]}'
        sleep 1
        loading= cancel=yes
        status HEALTH true
      elif [ -n \"$cancel\" ]; then
        cancel=
        refuse -32802
      else
        reply \"{\\\"kind\\\":\\\"full\\\",\\\"items\\\":$(found)}\"
      fi ;;
  esac
}
serve
"

const names =
  "names() {
  jq -nc --arg names \"${names:-}\" 'def at($line): {start: {line: $line, character: 0}};
    [{range: at(0), severity: 1, code: \"E0425\", message: \"no such value\"} | select($names != \"\")]
    + [{range: at(1), severity: 1, code: \"E0308\", message: \"expected i32\"},
      {range: at(2), severity: 1, code: \"E0559\", message: \"no such field\"}]'
}
"

/// Takes no file before it is ready, and pushes what it finds: of another file,
/// of the text before, and at last what it was asked for.
const jdtls =
  "case \" $* \" in *' --stdio '*) exit 2 ;; *' -data /'*'/workspace '*) ;; *) exit 2 ;; esac
publish() { tell textDocument/publishDiagnostics \"{\\\"uri\\\":\\\"$1\\\",\\\"diagnostics\\\":$2}\"; }
stale='[{\"range\":{\"start\":{\"line\":0,\"character\":0}},\"severity\":1,\"code\":\"9\",\"message\":\"stale\"}]'
on_message() {
  case \"$method\" in
    initialize)
      asked '.params.initializationOptions.settings.java.autobuild.enabled == false' || exit 2
      reply '{\"capabilities\":{}}' ;;
    initialized)
      tell language/status '{\"type\":\"Starting\",\"message\":\"ServiceReady soon\"}'
      sleep 1
      # Whoever did not wait has written by now.
      ! read -r -t 0 || exit 2
      tell language/status '{\"type\":\"ServiceReady\",\"message\":\"ServiceReady\"}' ;;
    workspace/executeCommand)
      asked '.params.command == \"java.project.refreshDiagnostics\"
        and .params.arguments[1:] == [\"thisFile\", false, true]' || exit 2
      # Java leaves letters and brackets of a path as they are.
      uri=\"$(jq -r '.params.arguments[0]' <<<\"$message\")\"
      uri=\"$(printf '%b' \"${uri//%/\\\\x}\")\" uri=\"${uri// /%20}\"
      publish \"$uri\" \"$stale\"
      publish \"$uri\" \"$(found)\"
      publish \"${uri%/*}/Other.java\" \"$stale\"
      reply null ;;
  esac
}
serve
"

fn healthy() -> String {
  string.replace(rust_analyzer, "HEALTH", "ok")
}

fn servers() -> List(#(String, String, String)) {
  [
    #("gopls", gopls, ".go"),
    #("rust-analyzer", healthy(), ".rs"),
    #("jdtls", jdtls, ".java"),
  ]
}

fn write(
  directory: String,
  path: String,
  file: String,
  text: String,
) -> String {
  edits.tool(directory, path, "write", [#("path", file), #("content", text)])
}

pub fn only_what_the_edit_introduced_is_told_test() -> Nil {
  use #(name, body, ending) <- list.each(servers())
  use directory <- real_shell.in_directory
  let path = edits.stand_in(directory, name, server <> body)
  let file = "дом (1) it's/a b" <> ending
  let new = write(directory, path, file, "one\n    bad one\n")
  assert edits.errors(new) == "line 2, column 5: bad one"
  let edit = fn(old, new) {
    edits.tool(directory, path, "edit", [
      #("path", file),
      #("old_text", old),
      #("new_text", new),
    ])
  }
  assert edits.errors(edit("one\n ", "first\nsecond\n ")) == ""
  assert edits.errors(edit("second", "    bad two"))
    == "line 2, column 5: bad two"
}

/// A module of a Java build needs the build above it, up to the repository.
pub fn the_root_is_the_project_of_the_language_test() -> Nil {
  use #(name, body, file, root) <- list.each([
    #("gopls", gopls, "go/web/a.go", "go"),
    #("rust-analyzer", healthy(), "rust/web/src/a.rs", "rust/web"),
    #("jdtls", jdtls, "java/web/src/A.java", "java"),
  ])
  use directory <- real_shell.in_directory
  let path = edits.stand_in(directory, name, server <> body)
  let made =
    edits.shell_says(
      directory,
      "mkdir -p go/web rust/web/src java/.git java/web/src
touch pom.xml go/go.mod go/web/package.json rust/Cargo.toml rust/web/Cargo.toml java/pom.xml java/web/pom.xml",
    )
  assert made == ""
  assert edits.errors(write(directory, path, file, "bad"))
    == "line 1, column 5: bad"
  let expected = edits.shell_says(directory, "realpath " <> root)
  assert edits.shell_says(directory, "cat bin/roots") == expected
}

/// Names that nothing defines are told only when they are asked for. In a project
/// loaded in part, such as one without the sources of `std`, good names look the
/// same, so only the other errors are told.
pub fn an_unknown_rust_name_is_told_when_the_project_is_loaded_test() -> Nil {
  use #(health, errors) <- list.each([
    #(
      "ok",
      "line 1, column 1: no such value\nline 2, column 1: expected i32\nline 3, column 1: no such field",
    ),
    #(
      "warning",
      "line 2, column 1: expected i32\nline 3, column 1: no such field",
    ),
  ])
  use directory <- real_shell.in_directory
  let body =
    rust_analyzer
    |> string.replace("HEALTH", health)
    |> string.replace(
      "reply '{}'",
      "asked .params.initializationOptions.diagnostics.experimental.enable && names=yes
      reply '{}'",
    )
    |> string.replace("$(found)", "$(names)")
  let path = edits.stand_in(directory, "rust-analyzer", server <> names <> body)
  assert edits.errors(write(directory, path, "a.rs", "bad")) == errors
}

pub fn a_project_that_did_not_load_tells_nothing_test() -> Nil {
  use directory <- real_shell.in_directory
  let broken = string.replace(rust_analyzer, "HEALTH", "error")
  let path = edits.stand_in(directory, "rust-analyzer", server <> broken)
  assert write(directory, path, "a.rs", "bad") == "wrote 3 bytes to a.rs"
}

/// An agent that is not root installs a server into its home directory, which
/// `PATH` does not name.
pub fn a_server_in_the_home_directory_is_found_test() -> Nil {
  use #(name, body, file, home) <- list.each([
    #("gopls", gopls, "a.go", "go/bin"),
    #("rust-analyzer", healthy(), "a.rs", ".cargo/bin"),
  ])
  use directory <- real_shell.in_directory
  let _ = edits.stand_in(directory, name, server <> body)
  let moved =
    edits.shell_says(directory, "mkdir -p " <> home <> " && mv bin/* " <> home)
  assert moved == ""
  let path = "HOME=\"$PWD\" PATH=/usr/bin:/bin"
  assert edits.errors(write(directory, path, file, "bad"))
    == "line 1, column 5: bad"
}

/// Without a server only the first command runs, and it keeps no copy.
pub fn a_missing_server_costs_no_check_test() -> Nil {
  use #(_, _, ending) <- list.each(servers())
  use directory <- real_shell.in_directory
  let path = "echo >> commands; HOME=\"$PWD\" PATH=/usr/bin:/bin"
  let file = "a" <> ending
  assert write(directory, path, file, "bad") == "wrote 3 bytes to " <> file
  assert edits.shell_says(directory, "wc -l < commands") == "2"
}
