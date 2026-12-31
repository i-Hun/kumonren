//// What a language server in the sandbox says about an edit. The
//// server lives for one report. Nothing here can fail the edit: whatever goes
//// wrong leaves the report of the edit as it was.

import agent_loop/sandbox_tools/commands
import agent_loop/sandbox_tools/domain.{type Request}
import agent_loop/sandbox_tools/ports as sandbox
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Time of the server, and of the sandbox command around it.
const server_seconds = 20

const command_seconds = 30

const before = "/tmp/kumonren-lsp.before"

/// Endings of names, the server that reads such a file and its language. Any
/// other file costs no command.
const languages = [
  #(".py", "pyright-langserver", "python"),
  #(".pyi", "pyright-langserver", "python"),
  #(".ts", "typescript-language-server", "typescript"),
  #(".mts", "typescript-language-server", "typescript"),
  #(".cts", "typescript-language-server", "typescript"),
  #(".tsx", "typescript-language-server", "typescriptreact"),
  #(".js", "typescript-language-server", "javascript"),
  #(".mjs", "typescript-language-server", "javascript"),
  #(".cjs", "typescript-language-server", "javascript"),
  #(".jsx", "typescript-language-server", "javascriptreact"),
  #(".go", "gopls", "go"),
  #(".rs", "rust-analyzer", "rust"),
  #(".java", "jdtls", "java"),
]

/// A file that a language server reads.
pub opaque type Checked {
  Checked(file: String, server: String, language: String)
}

/// Where `go install` and rustup put programs of a person who is not root.
const programs =
  "PATH=\"$PATH:${HOME:-/}/go/bin:${HOME:-/}/.cargo/bin\"
"

/// Keeps the file as it was. A file that is not there yet has no old errors.
/// Without the server there is nothing to keep, and no second command.
const keep =
  "command -v \"$3\" >/dev/null && command -v jq >/dev/null || exit 1
rm -f -- \"$2\" || exit 1
[ ! -f \"$1\" ] || cp -- \"$1\" \"$2\""

/// A client of one language server: initialize, open the old text, ask for its
/// errors, change to the new one, ask again, print the errors that only the new
/// one has. It waits for answers to its own requests, never for diagnostics
/// that a server pushes: how late those come is a guess. The Java server gives
/// no errors in an answer, but pushes them before it answers a refresh. What it
/// cannot do ends it without a word, and errors of its own never reach the
/// output.
const client =
  "set -u
exec 2>/dev/null
# A server out of memory must not leave its core in the project.
ulimit -c 0
file=\"$1\" before=\"$2\" limit=\"$3\" server=\"$4\" language=\"$5\" pid= scratch=
trap '[ -z \"$pid\" ] || { kill \"$pid\"; wait \"$pid\"; }; rm -rf -- \"$before\" ${scratch:+\"$scratch\"}' EXIT
scratch=\"$(mktemp -d)\" || exit 0
# `ready` is empty while a server still loads the project and says so.
start=(\"$server\") options='{}' ready=yes
case \"$server\" in
  gopls) markers='go.mod go.work' options='{\"pullDiagnostics\": true}' ;;
  # Without `cargo check`: it reads the disk, which has only the new text.
  # Unknown names are among the experimental errors.
  rust-analyzer) markers='Cargo.toml rust-project.json' ready=
    options='{\"checkOnSave\": false, \"cachePriming\": {\"enable\": false},
      \"diagnostics\": {\"experimental\": {\"enable\": true}}}' ;;
  # Without builds, which would write classes into the project.
  jdtls) markers='pom.xml build.gradle build.gradle.kts settings.gradle settings.gradle.kts' ready=
    start+=(--jvm-arg=-Xms128M --jvm-arg=-Xmx768M -data \"$scratch/workspace\")
    options='{\"settings\": {\"java\": {\"autobuild\": {\"enabled\": false}}}}' ;;
  *) markers='pyrightconfig.json pyproject.toml tsconfig.json jsconfig.json package.json'
    start+=(--stdio) options='{\"disableAutomaticTypingAcquisition\": true}' ;;
esac
file=\"$(realpath -- \"$file\")\" || exit 0
root= directory=\"${file%/*}\"
while [ -n \"$directory\" ]; do
  for marker in $markers .git; do
    [ -e \"$directory/$marker\" ] || continue
    [ \"$marker\" = .git ] && [ -n \"$root\" ] || root=\"$directory\"
    # Modules of a Java build need the builds above them, up to the repository.
    [ \"$language\" = java ] && [ \"$marker\" != .git ] || break 2
  done
  directory=\"${directory%/*}\"
done
[ -n \"$root\" ] || root=\"${file%/*}\"
# A project whose check did not end in time is left alone for half an hour.
slow=\"/tmp/kumonren-lsp.slow.$(printf '%s\\n' \"$server\" \"$root\" | sha256sum | cut -c 1-64)\"
find /tmp -maxdepth 1 -name 'kumonren-lsp.slow.*' -mmin +30 -delete
[ ! -e \"$slow\" ] || exit 0
# Packages of the project are in its own environment, here or further up.
python= directory=\"${file%/*}\"
while [ \"$language\" = python ]; do
  for name in .venv venv; do
    [ -x \"$directory/$name/bin/python\" ] && python=\"$directory/$name/bin/python\" && break 2
  done
  [ -n \"$directory\" ] || break
  directory=\"${directory%/*}\"
done
uri() { jq -rn --arg path \"$1\" '\"file://\" + ($path | split(\"/\") | map(@uri) | join(\"/\"))'; }
document=\"$(uri \"$file\")\" folder=\"$(uri \"${root:-/}\")\"
# Lengths of messages are in bytes.
export LC_ALL=C NODE_OPTIONS=--max-old-space-size=768 TMPDIR=\"$scratch\"
cd -- \"${root:-/}\" || exit 0
coproc lsp { exec timeout --kill-after=2 \"$limit\" \"${start[@]}\"; }
pid=$!
exec {out}<&\"${lsp[0]}\" {in}>&\"${lsp[1]}\"
SECONDS=0
send() { printf 'Content-Length: %d\\r\\n\\r\\n%s' \"${#1}\" \"$1\" >&\"$in\"; }
# Keeps what a server tells on its own: whether it has loaded the project, and
# the errors that the Java server pushed last.
loading= pushed= health=ok partial=
news() {
  local target
  case \"$message\" in
    *'\"experimental/serverStatus\"'*)
      jq -e '.params.health == \"error\" and .params.quiescent' <<<\"$message\" >/dev/null && exit 0
      ready=\"$(jq -r '.params | select(.quiescent) | \"yes\"' <<<\"$message\")\"
      health=\"$(jq -r .params.health <<<\"$message\")\"
      [ -n \"$ready\" ] || loading=yes ;;
    *'\"language/status\"'*)
      ready=\"$ready$(jq -r '.params | select(.type == \"ServiceReady\") | \"yes\"' <<<\"$message\")\" ;;
    *'\"textDocument/publishDiagnostics\"'*)
      target=\"$(jq -r '.params.uri' <<<\"$message\")\"
      # A server may escape other characters than we do.
      [ \"$(printf '%b' \"${target//%/\\\\x}\")\" != \"file://$file\" ] || pushed=\"$message\" ;;
  esac
  return 0
}
receive() {
  local line length=
  while IFS= read -r -t \"$1\" -u \"$out\" line; do
    line=\"${line%$'\\r'}\"
    case \"$line\" in
      Content-Length:*) length=\"${line##* }\" ;;
      '') [ -n \"$length\" ] && IFS= read -r -N \"$length\" -t 5 -u \"$out\" message && news; return ;;
    esac
  done
  return 1
}
# A server waits for the answers to its own requests.
answer() {
  local reply
  reply=\"$(jq -c --arg python \"$python\" 'select(has(\"id\") and has(\"method\")) | {jsonrpc: \"2.0\", id,
    result: (if .method == \"workspace/configuration\" then [.params.items[]
      | if .section == \"python\" and $python != \"\" then {pythonPath: $python} else null end] else null end)}' <<<\"$message\")\"
  [ -z \"$reply\" ] || send \"$reply\"
}
# No answer: the server ended by itself, or it had no more time.
late() {
  [ \"$SECONDS\" -lt \"$((limit - 1))\" ] || printf '%s\\n' \"$root\" > \"$slow\"
  exit 0
}
next() {
  [ \"$SECONDS\" -lt \"$limit\" ] && receive \"$((limit - SECONDS))\" || late
  answer
}
loaded() { while [ -z \"$ready\" ]; do next; done; }
# METHOD PARAMS: leaves the response in `message`. Without a result, the end.
id=0
ask() {
  id=$((id + 1))
  send \"$(jq -nc --argjson id \"$id\" --arg method \"$1\" --argjson params \"$2\" \\
    '{jsonrpc: \"2.0\", id: $id, method: $method, params: $params}')\"
  while :; do
    next
    jq -e --argjson id \"$id\" '.id == $id and (has(\"method\") | not)' <<<\"$message\" >/dev/null && break
  done
  jq -e 'has(\"result\")' <<<\"$message\" >/dev/null && return
  # The content was modified or the server cancelled the request: once more.
  jq -e '.error.code == (-32801, -32802)' <<<\"$message\" >/dev/null || exit 0
  sleep 0.2
  ask \"$1\" \"$2\"
}
notify() { send \"{\\\"jsonrpc\\\":\\\"2.0\\\",\\\"method\\\":\\\"$1\\\",\\\"params\\\":$2}\"; }
# Sets `found` to the errors of the text that the server holds now.
check() {
  local kind part
  local listed='[.[] | select((.severity // 1) == 1)
    | {code, message, line: (.range.start.line + 1), column: (.range.start.character + 1)}]'
  if [ \"$server\" = jdtls ]; then
    pushed=
    ask workspace/executeCommand \"$(jq -nc --arg uri \"$document\" \\
      '{command: \"java.project.refreshDiagnostics\", arguments: [$uri, \"thisFile\", false, true]}')\"
    found=\"$(jq -ce \".params.diagnostics | $listed\" <<<\"$pushed\")\" || exit 0
    return
  elif [ \"$server\" != typescript-language-server ]; then
    # A server that began to load again knew less than the whole project.
    while :; do
      loaded
      loading=
      ask textDocument/diagnostic \"$(jq -nc --arg uri \"$document\" '{textDocument: {uri: $uri}}')\"
      [ -n \"$loading\" ] || break
    done
    [ \"$health\" = ok ] || partial=yes
    found=\"$(jq -ce \".result.items | arrays | $listed\" <<<\"$message\")\" || exit 0
    return
  fi
  found='[]'
  for kind in syntacticDiagnosticsSync semanticDiagnosticsSync; do
    ask workspace/executeCommand \"$(jq -nc --arg kind \"$kind\" --arg file \"$file\" \\
      '{command: \"typescript.tsserverRequest\", arguments: [$kind, {file: $file}]}')\"
    part=\"$(jq -ce '.result | select(.success) | [.body[] | select(.category == \"error\")
      | {code, message: .text, line: .start.line, column: .start.offset}]' <<<\"$message\")\" || exit 0
    found=\"$(printf '%s\\n%s\\n' \"$found\" \"$part\" | jq -cs add)\"
  done
}
ask initialize \"$(jq -nc --arg uri \"$folder\" --argjson options \"$options\" '{processId: null, rootUri: $uri,
  workspaceFolders: [{uri: $uri, name: \"workspace\"}],
  capabilities: {workspace: {configuration: true}, textDocument: {diagnostic: {dynamicRegistration: true}},
    experimental: {serverStatusNotification: true}},
  initializationOptions: $options}')\"
notify initialized '{}'
loaded
open() {
  notify textDocument/didOpen \"$(jq -Rsc --arg uri \"$document\" --arg language \"$language\" \\
    '{textDocument: {uri: $uri, languageId: $language, version: 1, text: .}}' \"$1\")\"
}
old='[]'
if [ -f \"$before\" ]; then
  open \"$before\"
  check
  old=\"$found\"
  notify textDocument/didChange \"$(jq -Rsc --arg uri \"$document\" \\
    '{textDocument: {uri: $uri, version: 2}, contentChanges: [{text: .}]}' \"$file\")\"
else
  open \"$file\"
fi
check
# Errors are matched by code and message: an edit moves lines. Rust that is
# loaded in part, as without the sources of `std`, does not know good names.
printf '%s\\n%s\\n' \"$old\" \"$found\" | jq -rs --arg partial \"$partial\" '
  def key: [.code, .message];
  reduce .[0][] as $seen (.[1];
    (map(key) | index([$seen | key])) as $at | if $at == null then . else del(.[$at]) end)
  | map(select($partial == \"\" or (.code
    | IN(\"E0282\", \"E0425\", \"E0432\", \"E0559\", \"E0599\", \"E0618\", \"unresolved-macro-call\") | not)))
  | .[:20][]
  | \"line \\(.line), column \\(.column): \\(.message | gsub(\"\\\\s+\"; \" \"))\"'
"

/// The file of an edit that a language server reads, as the model named it.
fn checked(request: Request) -> Option(Checked) {
  let path = case request {
    domain.Write(path:, ..) | domain.Edit(path:, ..) -> Some(path)
    domain.Read(..)
    | domain.Search(..)
    | domain.Bash(..)
    | domain.Start(..)
    | domain.Processes
    | domain.Output(..)
    | domain.Await(..)
    | domain.Kill(..) -> None
  }
  option.then(path, fn(path) {
    list.find(languages, fn(entry) { string.ends_with(path, entry.0) })
    |> option.from_result
    |> option.map(fn(entry) {
      Checked(file: commands.file(path), server: entry.1, language: entry.2)
    })
  })
}

/// The time that the commands around an edit may add to it.
pub fn seconds(request: Request) -> Int {
  case checked(request) {
    Some(_) -> 2 * command_seconds
    None -> 0
  }
}

/// Keeps the file as it is now. Gives it back if it can be checked later.
pub fn baseline(sandbox: sandbox.Sandbox, request: Request) -> Option(Checked) {
  option.then(checked(request), fn(file) {
    let script =
      commands.with_arguments(programs <> keep, [file.file, before, file.server])
    case sandbox.run(script, command_seconds) {
      Ok(sandbox.Output(exit_code: 0, ending: sandbox.Exited, ..)) -> Some(file)
      Ok(sandbox.Output(..))
      | Error(sandbox.Unavailable)
      | Error(sandbox.NotRunning)
      | Error(sandbox.Refused(..)) -> None
    }
  })
}

/// The report of a done edit, followed by the errors it introduced.
pub fn after(
  sandbox: sandbox.Sandbox,
  file: Option(Checked),
  report: String,
) -> String {
  case file {
    Some(file) -> {
      let script =
        commands.with_arguments(programs <> client, [
          file.file,
          before,
          int.to_string(server_seconds),
          file.server,
          file.language,
        ])
      case sandbox.run(script, command_seconds) {
        Ok(sandbox.Output(text:, exit_code: 0, ending: sandbox.Exited, ..)) ->
          case string.trim(text) {
            "" -> report
            errors -> report <> "\nThis edit introduced errors:\n" <> errors
          }
        Ok(sandbox.Output(..))
        | Error(sandbox.Unavailable)
        | Error(sandbox.NotRunning)
        | Error(sandbox.Refused(..)) -> report
      }
    }
    None -> report
  }
}
