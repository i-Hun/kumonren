//// A machine has only two requests. In particular it never loads the person's
//// login, sends a cookie or follows a redirect. It repeats the report of a result,
//// of which the hub keeps one, and nothing else.

import cli/api
import cli/exit
import cli/hub
import cli/machine_command
import cli/machine_policy
import ffi
import gleam/bool
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/io
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import input

/// The agent seldom needs the machine, but after one command soon the next.
const idle_ms = 5000

const busy_ms = 1000

/// How many requests follow a command that fast: about a minute.
const busy_requests = 60

type Machine {
  Machine(url: String, headers: List(#(String, String)), desk: Desk)
}

pub type Closed {
  Closed
}

/// Where the person decides: the terminal of `machine`, or `machine review`
/// beside the service.
pub type Desk {
  Desk(
    ask: fn(String, machine_command.Deadline) -> machine_command.Reply,
    /// Shows a command that starts without a question.
    show: fn(String) -> Result(Nil, Closed),
    /// Waits this many milliseconds. False once the desk is closed.
    open: fn(Int) -> Bool,
    /// The policy files, the one that decides first.
    policies: List(String),
  )
}

pub fn run(url: String, policies: List(String)) -> exit.Code {
  use url <- origin(url)
  use credential <- redirected
  case open_terminal() {
    Ok(answers) -> serve(url, credential, terminal(answers, policies))
    Error(code) -> code
  }
}

/// Goes on with the address of a hub that a credential may be sent to.
pub fn origin(url: String, next: fn(String) -> exit.Code) -> exit.Code {
  case uri.parse(url) {
    Ok(
      uri.Uri(
        scheme: Some("https"),
        userinfo: None,
        host: Some(host),
        path: path,
        query: None,
        fragment: None,
        ..,
      ) as origin,
    )
      if host != "" && { path == "" || path == "/" }
    -> next(uri.to_string(uri.Uri(..origin, path: "")))
    _ -> stop("Expected a hub origin: https://HOST[:PORT]", exit.Usage)
  }
}

/// Goes on with the credential from standard input, which is no terminal.
pub fn redirected(next: fn(String) -> exit.Code) -> exit.Code {
  let secret = case ffi.redirected_input() {
    True -> input.input(prompt: "")
    False -> Error(Nil)
  }
  case secret {
    Ok(value) ->
      case credential(value) {
        True -> next(value)
        False -> missing()
      }
    Error(Nil) -> missing()
  }
}

fn credential(value: String) -> Bool {
  case value {
    "machine_" <> token -> lower_hex(token, 64)
    _ -> False
  }
}

fn missing() -> exit.Code {
  stop("Redirect the machine credential to standard input.", exit.NotSignedIn)
}

fn lower_hex(value: String, size: Int) -> Bool {
  string.code_unit_size(value) == size && hex_digits(<<value:utf8>>)
}

fn hex_digits(bytes: BitArray) -> Bool {
  case bytes {
    <<>> -> True
    <<n, rest:bytes>> if { n >= 48 && n <= 57 } || { n >= 97 && n <= 102 } ->
      hex_digits(rest)
    _ -> False
  }
}

/// Polls until an error, a refused credential or a closed desk.
pub fn serve(url: String, credential: String, desk: Desk) -> exit.Code {
  poll(Machine(url, hub.headers(hub.Bearer(credential)), desk), 0)
}

fn terminal(
  answers: Subject(machine_command.Reply),
  policies: List(String),
) -> Desk {
  Desk(
    ask: fn(prompt, deadline) { ask(answers, prompt, deadline) },
    show: write,
    open: fn(milliseconds) {
      case process.receive(answers, milliseconds) {
        Ok(machine_command.NoAnswer) -> False
        Ok(machine_command.Answer(_)) | Error(Nil) -> True
      }
    },
    policies:,
  )
}

pub fn open_terminal() -> Result(Subject(machine_command.Reply), exit.Code) {
  let answers = process.new_subject()
  let ready = process.new_subject()
  process.spawn(fn() {
    case ffi.open_terminal() {
      Error(_) -> process.send(ready, False)
      Ok(terminal) -> {
        process.send(ready, True)
        read(terminal, answers, <<>>)
      }
    }
  })
  case process.receive_forever(ready) {
    True -> Ok(answers)
    False -> Error(disconnected())
  }
}

// Drain lines even while idle or running. Keep one byte beyond the longest
// possible answer so a longer line can never match by truncation.
fn read(
  terminal: ffi.Terminal,
  answers: Subject(machine_command.Reply),
  line: BitArray,
) -> Nil {
  case ffi.read_terminal_byte(terminal) {
    Error(_) -> process.send(answers, machine_command.NoAnswer)
    Ok(10) -> {
      process.send(answers, machine_command.Answer(<<line:bits, 10>>))
      read(terminal, answers, <<>>)
    }
    Ok(byte) ->
      case line {
        <<_:bytes-size(9)>> -> read(terminal, answers, line)
        _ -> read(terminal, answers, <<line:bits, byte>>)
      }
  }
}

// Discard complete lines already queued. A partial canonical line may still
// be in the kernel, so the fresh code is mandatory regardless of read timing.
pub fn ask(
  answers: Subject(machine_command.Reply),
  prompt: String,
  deadline: machine_command.Deadline,
) -> machine_command.Reply {
  case prompted(answers, prompt, write) {
    Error(Closed) -> machine_command.NoAnswer
    Ok(Nil) -> {
      let selector = process.new_selector() |> process.select(answers)
      case machine_command.wait(selector, deadline) {
        Ok(reply) -> reply
        Error(machine_command.Expired) -> machine_command.NoAnswer
      }
    }
  }
}

/// Shows the prompt. What the person typed before it does not answer it.
pub fn prompted(
  answers: Subject(machine_command.Reply),
  prompt: String,
  show: fn(String) -> Result(Nil, Closed),
) -> Result(Nil, Closed) {
  case process.receive(answers, 0) {
    Ok(machine_command.NoAnswer) -> Error(Closed)
    Ok(machine_command.Answer(_)) -> prompted(answers, prompt, show)
    Error(Nil) -> show(prompt)
  }
}

pub fn write(text: String) -> Result(Nil, Closed) {
  ffi.write_terminal(text) |> result.replace_error(Closed)
}

/// `busy` is how many more requests without work come fast.
fn poll(machine: Machine, busy: Int) -> exit.Code {
  // Leave time for completion within the hub's two-minute lease. An answer
  // after this local deadline cannot start a command, even after a suspend.
  let deadline = machine_command.deadline(110_000)
  let lease = machine_command.deadline(120_000)
  case post(machine, api.MachineClaim, "{}") {
    Ok(#(204, _, _)) -> {
      let pause = case busy > 0 {
        True -> busy_ms
        False -> idle_ms
      }
      case machine.desk.open(pause) {
        True -> poll(machine, busy - 1)
        False -> disconnected()
      }
    }
    Ok(#(200, _, bytes)) ->
      case proposal(bytes) {
        Ok(#(id, command, confirm)) -> {
          let answer = decide(machine.desk, command, confirm, deadline)
          case
            complete(id, answer, lease, post(machine, api.MachineComplete, _))
          {
            Ok(Nil) -> poll(machine, busy_requests)
            Error(code) -> code
          }
        }
        Error(_) -> stop("Invalid machine proposal.", exit.Refused)
      }
    other -> failed(other)
  }
}

/// Both the hub and the policy of this machine have to leave out the question.
pub fn decide(
  desk: Desk,
  command: String,
  confirm: Bool,
  deadline: machine_command.Deadline,
) -> machine_command.Outcome {
  case confirm || machine_policy.asks(desk.policies, command) {
    True -> machine_command.respond(command, deadline, desk.ask(_, deadline))
    False -> machine_command.run(command, deadline, desk.show)
  }
}

/// Reports until the hub answers or `until`, when its lease is over.
pub fn complete(
  id: String,
  answer: machine_command.Outcome,
  until: machine_command.Deadline,
  send: fn(String) -> Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(Nil, exit.Code) {
  case answer {
    // A completion lets the turn continue. Leave the claim to expire instead.
    machine_command.Unknown ->
      Error(stop(
        "Exit status unknown. Machine stopped. Check it before asking again.",
        exit.Refused,
      ))
    machine_command.Known(text, keep_polling) -> {
      let body =
        json.object([#("id", json.string(id)), #("result", json.string(text))])
        |> json.to_string
      let sent = case report(body, until, send) {
        Ok(#(204, _, _)) -> Ok(Nil)
        // After Stop, for example. The credential is still good.
        Ok(#(409, _, _)) -> {
          io.println_error("The hub no longer waits for this result.")
          Ok(Nil)
        }
        other -> Error(failed(other))
      }
      case sent {
        Ok(Nil) if !keep_polling -> Error(disconnected())
        _ -> sent
      }
    }
  }
}

/// A hub that restarts gives no reply or a 5xx for a while.
fn report(
  body: String,
  until: machine_command.Deadline,
  send: fn(String) -> Result(ffi.HttpReply, ffi.HttpFailure),
) -> Result(ffi.HttpReply, ffi.HttpFailure) {
  let reply = send(body)
  let unclear = case reply {
    Ok(#(status, _, _)) -> status >= 500
    Error(_) -> True
  }
  use <- bool.guard(!unclear || machine_command.over(until), reply)
  process.sleep(busy_ms)
  report(body, until, send)
}

pub type Failure {
  InvalidProposal
}

pub fn proposal(bytes: BitArray) -> Result(#(String, String, Bool), Failure) {
  let decoder = {
    use id <- decode.field("id", decode.string)
    use command <- decode.field("command", decode.string)
    // A hub that does not say wants the person at the terminal.
    use confirm <- decode.optional_field("confirm", True, decode.bool)
    decode.success(#(id, command, confirm))
  }
  case json.parse_bits(bytes, decoder) {
    Ok(#(id, command, confirm)) if command != "" ->
      case
        lower_hex(id, 32)
        && string.code_unit_size(command) <= 8192
        && !string.contains(command, "\u{0}")
      {
        True -> Ok(#(id, command, confirm))
        False -> Error(InvalidProposal)
      }
    _ -> Error(InvalidProposal)
  }
}

fn post(
  machine: Machine,
  operation: api.Operation,
  body: String,
) -> Result(ffi.HttpReply, ffi.HttpFailure) {
  ffi.http_post(
    url: machine.url <> api.path(operation),
    headers: machine.headers,
    content_type: "application/json",
    body: <<body:utf8>>,
    timeout_ms: 10_000,
  )
}

fn failed(reply: Result(ffi.HttpReply, ffi.HttpFailure)) -> exit.Code {
  case reply {
    Ok(#(401, _, _)) -> stop("Machine credential refused.", exit.NotSignedIn)
    Ok(_) ->
      stop(
        "Unexpected machine response. Check the machine before asking again.",
        exit.Refused,
      )
    Error(_) ->
      stop(
        "Lost contact. Check the machine before asking again.",
        exit.NoAnswer,
      )
  }
}

pub fn disconnected() -> exit.Code {
  stop(
    "Machine stopped. Check the terminal and any running commands.",
    exit.Refused,
  )
}

pub fn stop(message: String, code: exit.Code) -> exit.Code {
  io.println_error(message)
  code
}
