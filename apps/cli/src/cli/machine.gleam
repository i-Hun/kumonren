//// A machine has only two requests. In particular it never loads the person's
//// login, sends a cookie, follows a redirect or retries an uncertain request.

import cli/api
import cli/exit
import cli/hub
import cli/machine_command
import ffi
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/io
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import input

type Machine {
  Machine(
    url: String,
    headers: List(#(String, String)),
    answers: Subject(machine_command.Reply),
  )
}

pub fn run(url: String) -> exit.Code {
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
    -> start(uri.to_string(uri.Uri(..origin, path: "")))
    _ -> stop("Expected a hub origin: https://HOST[:PORT]", exit.Usage)
  }
}

fn start(url: String) -> exit.Code {
  let secret = case ffi.redirected_input() {
    True -> input.input(prompt: "")
    False -> Error(Nil)
  }
  case secret {
    Ok("machine_" <> token as value) ->
      case lower_hex(token, 64) {
        True -> connect(url, hub.headers(hub.Bearer(value)))
        False -> missing()
      }
    _ -> missing()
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

fn connect(url: String, headers: List(#(String, String))) -> exit.Code {
  case open_terminal() {
    Ok(answers) -> poll(Machine(url, headers, answers))
    Error(code) -> code
  }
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
  case process.receive(answers, 0) {
    Ok(machine_command.NoAnswer) -> machine_command.NoAnswer
    Ok(machine_command.Answer(_)) -> ask(answers, prompt, deadline)
    Error(Nil) ->
      case ffi.write_terminal(prompt) {
        Error(_) -> machine_command.NoAnswer
        Ok(Nil) -> {
          let selector = process.new_selector() |> process.select(answers)
          case machine_command.wait(selector, deadline) {
            Ok(reply) -> reply
            Error(machine_command.Expired) -> machine_command.NoAnswer
          }
        }
      }
  }
}

fn poll(machine: Machine) -> exit.Code {
  // Leave time for completion within the hub's two-minute lease. An answer
  // after this local deadline cannot start a command, even after a suspend.
  let deadline = machine_command.deadline(110_000)
  case post(machine, api.MachineClaim, "{}") {
    Ok(#(204, _, _)) ->
      case process.receive(machine.answers, 1000) {
        Ok(machine_command.NoAnswer) -> disconnected()
        Ok(machine_command.Answer(_)) | Error(Nil) -> poll(machine)
      }
    Ok(#(200, _, bytes)) ->
      case proposal(bytes) {
        Ok(#(id, command, confirm)) -> {
          let answer = case confirm {
            True ->
              machine_command.respond(command, deadline, ask(
                machine.answers,
                _,
                deadline,
              ))
            False -> machine_command.run(command, deadline, ffi.write_terminal)
          }
          case complete(id, answer, post(machine, api.MachineComplete, _)) {
            Ok(Nil) -> poll(machine)
            Error(code) -> code
          }
        }
        Error(_) -> stop("Invalid machine proposal.", exit.Refused)
      }
    other -> failed(other)
  }
}

pub fn complete(
  id: String,
  answer: machine_command.Outcome,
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
      case send(body) {
        Ok(#(204, _, _)) ->
          case keep_polling {
            True -> Ok(Nil)
            False -> Error(disconnected())
          }
        other -> Error(failed(other))
      }
    }
  }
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

fn disconnected() -> exit.Code {
  stop(
    "Machine stopped. Check the terminal and any running commands.",
    exit.Refused,
  )
}

fn stop(message: String, code: exit.Code) -> exit.Code {
  io.println_error(message)
  code
}
