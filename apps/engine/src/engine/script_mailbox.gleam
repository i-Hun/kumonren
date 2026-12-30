//// The numbered files of one detached run_script dispatch. A cursor says
//// what the engine may know of the current call; a reply takes precedence
//// over its in-flight cursor, even if the engine never advanced that cursor.

import agent_loop.{type SandboxFailure, type SandboxOutput}
import engine/script_runner
import engine/tools
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const calls_limit = 100

pub const request_limit = 1_000_000

pub const answers_limit = 20_000_000

pub const seconds = 300

// Enough UTF-8 bytes for the displayed characters, plus one to detect a cut.
const output_bytes = 120_001

pub type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

pub type Mailbox {
  Mailbox(directory: String, run: Run)
}

pub type Problem {
  Lost
  Unavailable
  Invalid
  BigRequest
  File(agent_loop.FileProblem)
}

pub type Phase {
  Ready
  InFlight(hash: String)
  Waiting(hash: String)
}

pub type Cursor {
  Cursor(number: Int, bytes: Int, phase: Phase)
}

pub const opening = Cursor(1, 0, Ready)

pub type Step {
  Pending
  Request(String)
  Ended(SandboxOutput)
}

const library = script_runner.mailbox_shell

const create = script_runner.mailbox_home <> "make_directory() {
  [ -e \"$1\" ] || mkdir -- \"$1\" || exit 83
  enter_directory \"$1\"
}
make_directory .kumonren
make_directory scripts
mkdir -- \"$leaf\""

const launch = library <> "[ ! -e live ] && [ ! -L live ] || exit 83
exec 9>live && flock -n 9 && [ ! -e cancel ] && regular run.py && regular script.py || exit 83
identity=$(boot) || exit 83
atomic cursor \"$2\" && atomic boot \"$identity\" || exit 83
setsid bash -c \"$3\" script-supervisor \"$root\" \"$4\" \"$5\" </dev/null >/dev/null 2>&1 &
"

pub fn start(
  box: Mailbox,
  initial: Run,
  script: String,
) -> Result(Nil, Problem) {
  use _ <- result.try(ask(Mailbox(..box, run: initial), create, [], 3))
  use _ <- result.try(put(box, "run.py", script_runner.source))
  use _ <- result.try(put(box, "script.py", script))
  ask(
    box,
    launch,
    [
      encode(opening),
      script_runner.supervisor,
      int.to_string(seconds),
      int.to_string(output_bytes),
    ],
    3,
  )
  |> result.replace(Nil)
}

pub fn attach(box: Mailbox) -> Result(Cursor, Problem) {
  use text <- result.try(ask(box, library <> "evidence || exit 80
regular cursor || exit 83
head -c 180 -- cursor", [], 3))
  case string.split(text, " ") {
    [number, bytes, phase, hash] -> {
      use number <- result.try(natural(number, calls_limit + 1))
      use bytes <- result.try(natural(bytes, answers_limit))
      case number, phase, hash {
        0, _, _ -> Error(Invalid)
        _, "ready", "-" -> Ok(Cursor(number, bytes, Ready))
        _, "flight", _ ->
          check_hash(hash)
          |> result.replace(Cursor(number, bytes, InFlight(hash)))
        _, "waiting", _ ->
          check_hash(hash)
          |> result.replace(Cursor(number, bytes, Waiting(hash)))
        _, _, _ -> Error(Invalid)
      }
    }
    _ -> Error(Invalid)
  }
}

fn check_hash(hash: String) -> Result(Nil, Problem) {
  case bit_array.base16_decode(hash) {
    Ok(bytes) ->
      bool.guard(bit_array.byte_size(bytes) != 32, Error(Invalid), fn() {
        Ok(Nil)
      })
    Error(Nil) -> Error(Invalid)
  }
}

fn encode(cursor: Cursor) -> String {
  let phase = case cursor.phase {
    Ready -> "ready -"
    InFlight(hash) -> "flight " <> hash
    Waiting(hash) -> "waiting " <> hash
  }
  int.to_string(cursor.number)
  <> " "
  <> int.to_string(cursor.bytes)
  <> " "
  <> phase
}

pub fn poll(box: Mailbox, number: Int) -> Result(Step, Problem) {
  let name = request_file(number)
  use text <- result.try(ask(
    box,
    script_runner.mailbox_poll,
    [
      name,
      int.to_string(request_limit),
      int.to_string(output_bytes - 1),
      int.to_string(output_bytes),
    ],
    3,
  ))
  case text {
    "pending" -> Ok(Pending)
    "request\n" <> request -> Ok(Request(request))
    "large" -> {
      use bytes <- result.try(
        agent_loop.read_sandbox_file(inside(box, name), name, request_limit)
        |> result.map_error(File),
      )
      bit_array.to_string(bytes)
      |> result.map(Request)
      |> result.replace_error(Invalid)
    }
    "exit\n" <> rest -> {
      use #(code, text) <- result.try(
        string.split_once(rest, "\n") |> result.replace_error(Invalid),
      )
      use code <- result.map(natural(code, 255))
      let ending = case code {
        142 -> agent_loop.timed_out
        _ -> agent_loop.exited
      }
      let extent = case string.code_unit_size(text) >= output_bytes {
        True -> agent_loop.cut
        False -> agent_loop.whole
      }
      Ended(agent_loop.sandbox_output(text, code, ending, extent))
    }
    _ -> Error(Invalid)
  }
}

pub fn flight(
  box: Mailbox,
  before: Cursor,
  hash: String,
) -> Result(Cursor, Problem) {
  let after = Cursor(..before, phase: InFlight(hash))
  use _ <- result.map(ask(box, library <> "valid && live || exit 80
current \"$2\" && regular \"$4\" || exit 83
[ \"$(head -c \"$6\" -- \"$4\" | sha256sum)\" = \"$5  -\" ] || exit 83
atomic cursor \"$3\" || exit 83", [
    encode(before),
    encode(after),
    request_file(before.number),
    hash,
    int.to_string(request_limit + 1),
  ], 3))
  after
}

pub fn waiting(
  box: Mailbox,
  cursor: Cursor,
  hash: String,
) -> Result(Nil, Problem) {
  advance(box, cursor, Cursor(..cursor, phase: Waiting(hash)))
}

fn advance(
  box: Mailbox,
  before: Cursor,
  after: Cursor,
) -> Result(Nil, Problem) {
  ask(box, library <> "evidence || exit 80
current \"$2\" && atomic cursor \"$3\" || exit 83", [
    encode(before),
    encode(after),
  ], 3)
  |> result.replace(Nil)
}

fn next(cursor: Cursor, size: Int) -> Cursor {
  Cursor(cursor.number + 1, cursor.bytes + size, Ready)
}

pub fn published(
  box: Mailbox,
  cursor: Cursor,
  hash: String,
) -> Result(Option(Cursor), Problem) {
  use size <- result.try(ask(box, library <> "evidence || exit 80
current \"$2\" || exit 83
if regular \"$3\"; then stat -c %s -- \"$3\"; else printf missing; fi", [
    encode(cursor),
    reply_file(cursor.number, hash),
  ], 3))
  case size {
    "missing" -> Ok(None)
    _ -> {
      use size <- result.try(natural(
        string.trim(size),
        answers_limit - cursor.bytes,
      ))
      use <- bool.guard(size == 0, Error(Invalid))
      let after = next(cursor, size)
      use _ <- result.map(advance(box, cursor, after))
      Some(after)
    }
  }
}

pub fn answer(
  box: Mailbox,
  cursor: Cursor,
  hash: String,
  reply: String,
) -> Result(Cursor, Problem) {
  let size = string.code_unit_size(reply)
  let after = next(cursor, size)
  let header = library <> "evidence || exit 80
current \"$2\" || exit 83
"
  let args = [encode(cursor), reply_file(cursor.number, hash), encode(after)]
  let publish = case size <= 14_000 {
    True ->
      ask(
        box,
        header <> "atomic \"$3\" \"$5\" && atomic cursor \"$4\" || exit 83",
        list.append(args, [reply]),
        3,
      )
    False -> {
      use _ <- result.try(put(box, ".staged", reply))
      ask(
        box,
        header
          <> "regular .staged && mv -fT -- .staged \"$3\" && atomic cursor \"$4\" || exit 83",
        args,
        3,
      )
    }
  }
  result.replace(publish, after)
}

pub fn clear(box: Mailbox) -> Result(Nil, Problem) {
  // Cancellation is understood by the session leader. Wait for its live lock
  // to close before removing its files. It can also be absent or not yet live.
  case ask(box, library <> "atomic cancel yes || exit 83
[ ! -L live ] && { [ ! -e live ] || regular live; } || exit 83
exec 9>>live && flock -w 3 9 || exit 83
cd -P -- .. && [ \"$PWD\" = \"$root/.kumonren/scripts\" ] || exit 83
[[ ! -L $leaf && ! -L $leaf/live && $leaf/live -ef /proc/self/fd/9 ]] || exit 83
rm -rf -- \"$leaf\"", [], 5) {
    Ok(_) | Error(Lost) -> Ok(Nil)
    Error(Unavailable) -> Error(Unavailable)
    Error(Invalid) -> Error(Invalid)
    Error(BigRequest) -> Error(BigRequest)
    Error(File(problem)) -> Error(File(problem))
  }
}

fn put(box: Mailbox, file: String, text: String) -> Result(Nil, Problem) {
  // The shared file sender keys its temporary chunks by filename and content.
  // Include this dispatch in the filename even when working inside its mailbox.
  let side = tools.digest(box.directory) <> "." <> file
  use _ <- result.try(
    agent_loop.write_sandbox_file(inside(box, side), side, <<text:utf8>>)
    |> result.map_error(File),
  )
  ask(
    box,
    library <> "regular \"$2\" && mv -fT -- \"$2\" \"$3\" || exit 83",
    [
      side,
      file,
    ],
    3,
  )
  |> result.replace(Nil)
}

/// File transfers also run from the checked mailbox directory. They cannot
/// reopen a workspace-relative path through a replaced parent.
fn inside(box: Mailbox, file: String) -> Run {
  fn(command, timeout) {
    send(box, script_runner.mailbox_enter <> "[ ! -L \"$3\" ] || exit 83
exec bash -c \"$2\"", [command, file], timeout)
  }
}

fn request_file(number: Int) -> String {
  int.to_string(number) <> ".request"
}

fn reply_file(number: Int, hash: String) -> String {
  int.to_string(number) <> "." <> hash <> ".reply"
}

fn natural(text: String, limit: Int) -> Result(Int, Problem) {
  case int.parse(text) {
    Ok(value) if value >= 0 && value <= limit ->
      case int.to_string(value) == text {
        True -> Ok(value)
        False -> Error(Invalid)
      }
    _ -> Error(Invalid)
  }
}

fn ask(
  box: Mailbox,
  script: String,
  arguments: List(String),
  timeout: Int,
) -> Result(String, Problem) {
  case send(box, script, arguments, timeout) {
    Ok(output)
      if output.ending == agent_loop.exited && output.extent == agent_loop.whole
    ->
      case output.exit_code {
        0 -> Ok(output.text)
        80 -> Error(Lost)
        82 -> Error(BigRequest)
        _ -> Error(Invalid)
      }
    Error(failure) if failure == agent_loop.sandbox_not_running -> Error(Lost)
    Ok(_) | Error(_) -> Error(Unavailable)
  }
}

fn send(
  box: Mailbox,
  script: String,
  arguments: List(String),
  timeout: Int,
) -> Result(SandboxOutput, SandboxFailure) {
  let arguments =
    [box.directory, ..arguments] |> list.map(quote) |> string.join(" ")
  box.run(
    "bash -c " <> quote(script) <> " script-mailbox " <> arguments,
    timeout,
  )
}

fn quote(word: String) -> String {
  "'" <> string.replace(word, "'", "'\"'\"'") <> "'"
}
