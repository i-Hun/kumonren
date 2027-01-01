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

const launch =
  "[ ! -e live ] && [ ! -L live ] || exit 83
exec 9>live && flock -n 9 && [ ! -e cancel ] && regular run.py && regular script.py || exit 83
identity=$(boot) || exit 83
atomic cursor \"$2\" && atomic boot \"$identity\" || exit 83
setsid bash -c \"$3\" script-supervisor \"$root\" \"$4\" \"$5\" </dev/null >/dev/null 2>&1 &
"

pub fn start(
  box: Mailbox,
  initial: Run,
  script: String,
  prefix: String,
) -> Result(Nil, Problem) {
  use _ <- result.try(ask(
    Mailbox(..box, run: initial),
    agent_loop.script_mailbox.create,
    [],
    3,
  ))
  use _ <- result.try(put(box, "run.py", script_runner.source))
  use _ <- result.try(put(box, "script.py", script))
  query(box, launch, [
    encode(opening),
    script_runner.supervisor(prefix),
    int.to_string(seconds),
    int.to_string(output_bytes),
  ])
  |> result.replace(Nil)
}

pub fn attach(box: Mailbox) -> Result(Cursor, Problem) {
  read_cursor(box, "evidence || exit 80\n")
}

/// Where a lost program stood: its files outlive its processes.
pub fn left_at(box: Mailbox) -> Result(Cursor, Problem) {
  read_cursor(box, "")
}

fn read_cursor(box: Mailbox, check: String) -> Result(Cursor, Problem) {
  use text <- result.try(
    query(box, check <> "regular cursor || exit 83\nhead -c 180 -- cursor", []),
  )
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
  case bit_array.base16_decode(hash) |> result.map(bit_array.byte_size) {
    Ok(32) -> Ok(Nil)
    _ -> Error(Invalid)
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
    agent_loop.script_mailbox.poll,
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
  use _ <- result.map(
    query(
      box,
      "valid && live || exit 80
current \"$2\" && regular \"$4\" || exit 83
[ \"$(head -c \"$6\" -- \"$4\" | sha256sum)\" = \"$5  -\" ] || exit 83
atomic cursor \"$3\" || exit 83",
      [
        encode(before),
        encode(after),
        request_file(before.number),
        hash,
        int.to_string(request_limit + 1),
      ],
    ),
  )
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
  query(
    box,
    "evidence || exit 80
current \"$2\" && atomic cursor \"$3\" || exit 83",
    [
      encode(before),
      encode(after),
    ],
  )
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
  use size <- result.try(
    query(
      box,
      "evidence || exit 80
current \"$2\" || exit 83
if regular \"$3\"; then stat -c %s -- \"$3\"; else printf missing; fi",
      [
        encode(cursor),
        reply_file(cursor.number, hash),
      ],
    ),
  )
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
  let header =
    "evidence || exit 80
current \"$2\" || exit 83
"
  let args = [encode(cursor), reply_file(cursor.number, hash), encode(after)]
  let publish = case size <= 14_000 {
    True ->
      query(
        box,
        header <> "atomic \"$3\" \"$5\" && atomic cursor \"$4\" || exit 83",
        list.append(args, [reply]),
      )
    False -> {
      use _ <- result.try(put(box, ".staged", reply))
      query(
        box,
        header
          <> "regular .staged && mv -fT -- .staged \"$3\" && atomic cursor \"$4\" || exit 83",
        args,
      )
    }
  }
  result.replace(publish, after)
}

pub fn clear(box: Mailbox) -> Result(Nil, Problem) {
  // Cancellation is understood by the session leader. Wait for its live lock
  // to close before removing its files. It can also be absent or not yet live.
  case
    ask(
      box,
      agent_loop.script_mailbox.cleanup,
      [],
      agent_loop.script_mailbox.clear_seconds,
    )
  {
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
  query(box, "regular \"$2\" && mv -fT -- \"$2\" \"$3\" || exit 83", [
    side,
    file,
  ])
  |> result.replace(Nil)
}

/// File transfers also run from the checked mailbox directory. They cannot
/// reopen a workspace-relative path through a replaced parent.
fn inside(box: Mailbox, file: String) -> Run {
  let script = agent_loop.script_mailbox.enter <> "[ ! -L \"$3\" ] || exit 83
exec bash -c \"$2\""
  fn(command, timeout) {
    let argv = [box.directory, command, file]
    box.run(agent_loop.script_mailbox.command(script, argv), timeout)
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

fn query(
  box: Mailbox,
  script: String,
  args: List(String),
) -> Result(String, Problem) {
  ask(box, agent_loop.script_mailbox.library <> script, args, 3)
}

fn ask(
  box: Mailbox,
  script: String,
  arguments: List(String),
  timeout: Int,
) -> Result(String, Problem) {
  let argv = [box.directory, ..arguments]
  let missing = agent_loop.script_mailbox.missing
  case box.run(agent_loop.script_mailbox.command(script, argv), timeout) {
    Ok(output)
      if output.ending == agent_loop.exited && output.extent == agent_loop.whole
    ->
      case output.exit_code {
        0 -> Ok(output.text)
        code if code == missing -> Error(Lost)
        82 -> Error(BigRequest)
        _ -> Error(Invalid)
      }
    Error(failure) if failure == agent_loop.sandbox_not_running -> Error(Lost)
    Ok(_) | Error(_) -> Error(Unavailable)
  }
}
