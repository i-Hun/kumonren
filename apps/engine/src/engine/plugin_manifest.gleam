//// What a plugin of a sandbox says about itself, and the texts that go between
//// the engine and its programs. Nothing here runs anything.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Manifest {
  Manifest(
    tools: List(CommandTool),
    /// By the name of the server: the command that serves MCP over stdio.
    servers: List(#(String, String)),
    before_tool: Option(String),
  )
}

pub type CommandTool {
  CommandTool(
    name: String,
    description: String,
    parameters: Json,
    command: String,
  )
}

/// A tool that an MCP server listed.
pub type Listed {
  Listed(name: String, description: String, parameters: Json)
}

/// What a hook says about a call.
pub type Verdict {
  Allow
  Change(arguments: String)
  Block(reason: String)
  /// Not an answer: the hook is broken.
  Unclear
}

/// A text that is not the JSON that is expected here.
pub type Unreadable {
  Unreadable
}

/// Why a call of an MCP tool has no result.
pub type CallError {
  CallError(message: String)
}

/// The names that a model accepts for a tool, without the separator.
pub fn is_name(name: String) -> Bool {
  name != ""
  && list.all(string.to_graphemes(name), string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-",
    _,
  ))
}

pub fn read(text: String) -> Result(Manifest, Unreadable) {
  json.parse(text, manifest()) |> result.replace_error(Unreadable)
}

fn manifest() -> Decoder(Manifest) {
  use tools <- decode.optional_field("tools", [], decode.list(command_tool()))
  use servers <- decode.optional_field(
    "mcp_servers",
    dict.new(),
    decode.dict(decode.string, server()),
  )
  use before_tool <- decode.optional_field(
    "hooks",
    None,
    decode.optionally_at(["before_tool"], None, decode.map(server(), Some)),
  )
  let servers =
    dict.to_list(servers)
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  decode.success(Manifest(tools:, servers:, before_tool:))
}

fn server() -> Decoder(String) {
  use command <- decode.field("command", decode.string)
  decode.success(command)
}

fn command_tool() -> Decoder(CommandTool) {
  use name <- decode.field("name", decode.string)
  use description <- decode.optional_field("description", "", decode.string)
  use parameters <- decode.optional_field(
    "parameters",
    no_parameters(),
    value(),
  )
  use command <- decode.field("command", decode.string)
  decode.success(CommandTool(name:, description:, parameters:, command:))
}

fn no_parameters() -> Json {
  json.object([
    #("type", json.string("object")),
    #("properties", json.object([])),
  ])
}

/// Any JSON value, to be written again as it came.
fn value() -> Decoder(Json) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, json.string), [
    decode.map(decode.int, json.int),
    decode.map(decode.float, json.float),
    decode.map(decode.bool, json.bool),
    decode.map(decode.list(value()), json.preprocessed_array),
    decode.map(decode.dict(decode.string, value()), object),
    decode.success(json.null()),
  ])
}

fn object(fields: Dict(String, Json)) -> Json {
  json.object(dict.to_list(fields))
}

const initialize =
  "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"kumonren\",\"version\":\"1\"}}}"

const initialized =
  "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"

const list_request = "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}"

/// The most pages of a listing after the first one.
const list_pages = "20"

/// The exit code of `listing` for a server that it did not start again.
const marked = 93

/// The exit code of `listing` when a later page is missing.
pub const incomplete = 94

/// Waiting this long for a server is worth not doing on every turn.
const slow_seconds = "5"

/// The wait for a marked server whose plugin has changed.
const retry_seconds = "8"

/// The request for one call. `arguments` must be a JSON object.
pub fn call_request(
  tool: String,
  arguments: String,
) -> Result(String, Unreadable) {
  use arguments <- result.try(
    json.parse(arguments, decode.dict(decode.string, value()))
    |> result.replace_error(Unreadable),
  )
  json.object([
    #("jsonrpc", json.string("2.0")),
    #("id", json.int(2)),
    #("method", json.string("tools/call")),
    #(
      "params",
      json.object([
        #("name", json.string(tool)),
        #("arguments", object(arguments)),
      ]),
    ),
  ])
  |> json.to_string
  |> Ok
}

/// Starts the server, sends one request and prints the line that answers it,
/// and the lines of as many further pages of a listing as it may ask for.
/// Arguments: directory, command, the three messages, seconds, pages.
const client =
  "cd -- \"$1\" || exit 90
coproc server { exec timeout \"$6\" bash -c \"$2\" 2>/dev/null; }
pid=$server_PID
exec {out}<&\"${server[0]}\" {in}>&\"${server[1]}\"
answer() {
  local line pattern='\"id\"[[:space:]]*:[[:space:]]*'\"$1\"'([^0-9]|$)'
  while IFS= read -r -t \"$2\" -u \"$out\" line; do
    if [[ $line =~ $pattern && ( $line == *'\"result\"'* || $line == *'\"error\"'* ) ]]; then
      printf '%s\\n' \"$line\"
      reply=$line
      return 0
    fi
  done
  return 1
}
printf '%s\\n' \"$3\" >&\"$in\"
answer 1 \"$6\" >/dev/null || exit 91
printf '%s\\n' \"$4\" \"$5\" >&\"$in\"
answer 2 \"$6\" || exit 92
next='\"nextCursor\"[[:space:]]*:[[:space:]]*\"(([^\"\\\\]|\\\\.)+)\"'
for ((id = 3; id < 3 + $7; id++)); do
  [[ $reply =~ $next ]] || break
  printf '{\"jsonrpc\":\"2.0\",\"id\":%s,\"method\":\"tools/list\",\"params\":{\"cursor\":\"%s\"}}\\n' \"$id\" \"${BASH_REMATCH[1]}\" >&\"$in\"
  answer \"$id\" \"$6\" || { kill \"$pid\" 2>/dev/null; exit 94; }
done
exec {in}>&-
kill \"$pid\" 2>/dev/null
exit 0"

/// The command that asks an MCP server of a plugin for one call.
pub fn ask(
  directory: String,
  command: String,
  request: String,
  seconds: String,
) -> String {
  exchange(directory, command, request, quoted(seconds), "0")
}

/// The command that asks a server for its tools. One that was slow not to
/// answer leaves a mark: for an hour it is not waited for again, or only
/// briefly when a file of the plugin has changed. `.tried` is the last such
/// brief try, which does not start the hour again. A mark with text is of a
/// later page, so only the first one is asked for. `server` is a name, so it is
/// also a part of a file name.
pub fn listing(
  directory: String,
  server: String,
  command: String,
  seconds: String,
) -> String {
  "cd -- "
  <> quoted(directory)
  <> " || exit 90; mark=.failed-"
  <> server
  <> "; seconds="
  <> quoted(seconds)
  <> " pages="
  <> list_pages
  <> "; last=$mark; [ -f $mark.tried ] && last=$mark.tried; if [ -n \"$(find $mark -mmin -60 2>/dev/null)\" ]; then if [ -n \"$(find . -type f ! -name '.failed-*' -newer $last 2>/dev/null | head -n 1)\" ]; then seconds="
  <> retry_seconds
  <> "; elif [ -s $mark ]; then pages=0; else exit "
  <> int.to_string(marked)
  <> "; fi; fi; SECONDS=0; "
  <> exchange(".", command, list_request, "\"$seconds\"", "\"$pages\"")
  <> "; status=$?; slow() { [ $SECONDS -ge "
  <> slow_seconds
  <> " ]; }; brief() { [ $seconds = "
  <> retry_seconds
  <> " ]; }; case $status in 0) if [ $pages = 0 ]; then status="
  <> int.to_string(incomplete)
  <> "; else rm -f $mark $mark.tried; fi ;; 91|92) if ! slow; then rm -f $mark $mark.tried; elif brief; then : > $mark.tried; else rm -f $mark.tried; : > $mark; fi ;; "
  <> int.to_string(incomplete)
  <> ") if slow; then rm -f $mark.tried; echo page > $mark; fi ;; esac; exit $status"
}

/// `seconds` and `pages` are words of the shell, quoted by the caller.
fn exchange(
  directory: String,
  command: String,
  request: String,
  seconds: String,
  pages: String,
) -> String {
  "bash -c "
  <> quoted(client)
  <> " mcp "
  <> string.join(
    list.map([directory, command, initialize, initialized, request], quoted),
    " ",
  )
  <> " "
  <> seconds
  <> " "
  <> pages
}

/// The command that gives a program of a plugin its input.
pub fn feed(
  directory: String,
  command: String,
  input: String,
  seconds: String,
) -> String {
  "cd -- "
  <> quoted(directory)
  <> " && printf %s "
  <> quoted(input)
  <> " | timeout "
  <> seconds
  <> " bash -c "
  <> quoted(command)
}

/// One word for the shell.
pub fn quoted(word: String) -> String {
  "'" <> string.replace(word, "'", "'\\''") <> "'"
}

/// The tools of the pages of a listing. A tool or a page that cannot be read
/// takes none of the others with it.
pub fn listed(lines: String) -> Result(List(Listed), Unreadable) {
  let tool = {
    use name <- decode.field("name", decode.string)
    use description <- decode.optional_field(
      "description",
      None,
      decode.optional(decode.string),
    )
    use parameters <- decode.optional_field(
      "inputSchema",
      None,
      decode.optional(value()),
    )
    decode.success(Listed(
      name:,
      description: option.unwrap(description, ""),
      parameters: option.lazy_unwrap(parameters, no_parameters),
    ))
  }
  let page = decode.at(["result", "tools"], decode.list(decode.dynamic))
  let pages =
    string.split(lines, "\n")
    |> list.filter_map(json.parse(_, page))
  case pages {
    [] -> Error(Unreadable)
    _ ->
      Ok(
        list.flatten(pages)
        |> list.filter_map(decode.run(_, tool)),
      )
  }
}

/// The text of the result of a call; `Error` holds what went wrong.
pub fn called(output: String) -> Result(String, CallError) {
  let line =
    string.split(output, "\n")
    |> list.find(string.starts_with(_, "{"))
    |> result.unwrap(output)
  let block = {
    use kind <- decode.field("type", decode.string)
    use text <- decode.optional_field("text", "", decode.string)
    decode.success(case kind {
      "text" -> text
      other -> "[" <> other <> " content is not supported]"
    })
  }
  let answered = {
    use blocks <- decode.subfield(["result", "content"], decode.list(block))
    use failed <- decode.then(decode.optionally_at(
      ["result", "isError"],
      False,
      decode.bool,
    ))
    decode.success(#(string.join(blocks, "\n"), failed))
  }
  case json.parse(line, answered) {
    Ok(#(text, False)) -> Ok(text)
    Ok(#(text, True)) -> Error(CallError(text))
    Error(_) ->
      Error(CallError(
        json.parse(line, decode.at(["error", "message"], decode.string))
        |> result.unwrap("the server gave no readable answer"),
      ))
  }
}

/// What a hook reads on its standard input.
pub fn hook_input(tool: String, arguments: String) -> String {
  let arguments =
    json.parse(arguments, value())
    |> result.lazy_unwrap(fn() { json.string(arguments) })
  json.object([#("tool", json.string(tool)), #("arguments", arguments)])
  |> json.to_string
}

/// No output allows the call.
pub fn verdict(output: String) -> Verdict {
  let output = string.trim(output)
  use <- bool.guard(output == "", Allow)
  let block = {
    use reason <- decode.field("block", decode.string)
    decode.success(Block(reason))
  }
  let change = {
    use arguments <- decode.field(
      "arguments",
      decode.dict(decode.string, value()),
    )
    decode.success(Change(json.to_string(object(arguments))))
  }
  json.parse(output, decode.one_of(block, [change])) |> result.unwrap(Unclear)
}
