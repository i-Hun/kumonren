//// A foreground command can explicitly make its stdout a request to the hub.
//// Neither the turn proof nor the launcher credential goes to the shell.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import launcher/hosts
import launcher/operation.{type Allowance, type Operation}
import sandbox.{type Output, type Refusal}
import wisp

/// A held call has an approval pending, not a shell result.
pub type Outcome {
  Answered(Output)
  Pending
}

/// Runs before leaving the hosts book and finishing command admission.
pub type Review =
  fn(Output, hosts.Book, List(sandbox.Host)) -> Result(Outcome, Refusal)

pub type Scope =
  fn(hosts.Book, List(sandbox.Host)) -> Result(Outcome, Refusal)

pub type Command {
  Plain(String)
  Keyed(script: String, call_id: Option(String))
}

type Request {
  Request(
    key: String,
    host: String,
    method: String,
    path: String,
    /// The JSON body in base64, so that the request holds no escapes.
    body: Option(String),
  )
}

pub fn command(
  admission: Option(Operation),
  command: Command,
  allowed: Allowance,
  run: fn(String, Review) -> Result(Outcome, Refusal),
) -> Result(Outcome, Refusal) {
  case command {
    Keyed(text, call_id) -> {
      let outcome = case admission {
        None -> Error(sandbox.InvalidCommand)
        Some(operation) -> {
          use script <- result.try(producer(text))
          use output, book, ceiling <- run(script)
          use request <- result.try(read(output))
          use _ <- result.try(check_host(
            book,
            ceiling,
            operation,
            allowed,
            request.host,
          ))
          callback(operation, request, call_id)
        }
      }
      result.map_error(outcome, refused)
    }
    Plain(text) -> run(text, fn(output, _, _) { Ok(Answered(output)) })
  }
}

/// The target is supplied by the hub from the held call, never from a shell.
pub fn resume(
  admission: Option(Operation),
  call_id: String,
  allowed: Allowance,
  scoped: fn(Scope) -> Result(Outcome, Refusal),
) -> Result(Outcome, Refusal) {
  let outcome = case admission {
    None -> Error(sandbox.InvalidCommand)
    Some(operation) -> {
      use book, ceiling <- scoped
      let key = #("call_id", json.string(call_id))
      use host <- result.try(target(operation, key))
      use _ <- result.try(check_host(book, ceiling, operation, allowed, host))
      operation.keyed(operation, "keyed-resume", [
        key,
        #("host", json.string(host)),
      ])
      |> reply(approval_aware: True)
    }
  }
  result.map_error(outcome, refused)
}

fn check_host(
  book: hosts.Book,
  ceiling: List(sandbox.Host),
  operation: Operation,
  allowed: Allowance,
  host: String,
) -> Result(Nil, Refusal) {
  use current <- result.try(
    hosts.current(book, operation.name)
    |> result.replace_error(sandbox.InvalidCommand),
  )
  let permitted = sandbox.both(allowed.hosts, current)
  case sandbox.may_reach(ceiling, permitted, host) {
    True -> Ok(Nil)
    False -> Error(sandbox.InvalidCommand)
  }
}

fn target(
  operation: Operation,
  key: #(String, json.Json),
) -> Result(String, Refusal) {
  case operation.keyed(operation, "keyed-target", [key]) {
    Ok(#(200, body)) -> {
      use host <- result.try(
        bit_array.to_string(body) |> result.replace_error(unknown),
      )
      case sandbox.host_names(host) {
        // A keyed request goes to one host over HTTPS.
        Ok([literal]) if literal == host ->
          case string.contains(host, "*") || string.contains(host, ":") {
            True -> Error(unknown)
            False -> Ok(host)
          }
        Ok(_) | Error(_) -> Error(unknown)
      }
    }
    Ok(#(status, _)) if status >= 400 && status < 500 ->
      Error(sandbox.InvalidCommand)
    Ok(_) | Error(_) -> Error(unknown)
  }
}

const limit = 4096

/// run-command.sh merges stderr and removes NUL and broken UTF-8. Encode
/// stdout first and mark the end only after a successful pipeline. Keep one
/// extra byte to distinguish too much from exactly enough.
pub fn producer(text: String) -> Result(String, Refusal) {
  let wrapper = <<"exec 2>/dev/null\nset -o pipefail\nbash -c -- '">>
  let end =
    "' | head -c " <> int.to_string(limit + 1) <> " | base64 -w0 && printf ."
  let quoted = quote(<<text:utf8>>, wrapper)
  bit_array.to_string(<<quoted:bits, end:utf8>>)
  |> result.replace_error(sandbox.InvalidCommand)
}

/// Bash sees the byte, even in a grapheme with a combining mark.
fn quote(input: BitArray, out: BitArray) -> BitArray {
  case input {
    <<"'", rest:bytes>> -> quote(rest, <<out:bits, "'\\''">>)
    <<byte, rest:bytes>> -> quote(rest, <<out:bits, byte>>)
    _ -> out
  }
}

fn decoder() -> decode.Decoder(Request) {
  use key <- decode.field("key", decode.string)
  use host <- decode.field("host", decode.string)
  use method <- decode.field("method", decode.string)
  use path <- decode.field("path", decode.string)
  use body <- decode.optional_field(
    "body",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(Request(key, host, method, path, body))
}

fn read(output: Output) -> Result(Request, Refusal) {
  case
    output.exit_code == 0
    && output.ending == sandbox.Exited
    && output.extent == sandbox.Whole
  {
    True -> {
      case string.split_once(output.text, ".") {
        Ok(#(encoded, "")) -> decode_request(encoded)
        Ok(_) | Error(_) -> Error(sandbox.InvalidCommand)
      }
    }
    False -> Error(sandbox.InvalidCommand)
  }
}

fn decode_request(encoded: String) -> Result(Request, Refusal) {
  use bytes <- result.try(
    bit_array.base64_decode(encoded)
    |> result.replace_error(sandbox.InvalidCommand),
  )
  use <- bool.guard(
    bit_array.byte_size(bytes) > limit,
    Error(sandbox.InvalidCommand),
  )
  use request <- result.try(
    json.parse_bits(bytes, decoder())
    |> result.replace_error(sandbox.InvalidCommand),
  )
  let quotes = case request.body {
    None -> 16
    Some(_) -> 20
  }
  case exact_fields(bytes, quotes) {
    True -> Ok(request)
    False -> Error(sandbox.InvalidCommand)
  }
}

/// JSON decoding merges duplicate names. Require literal strings without
/// escapes: each of the four required pairs accounts for four quotes.
fn exact_fields(bytes: BitArray, remaining: Int) -> Bool {
  case bytes {
    <<"\\", _:bytes>> -> False
    <<"\"", rest:bytes>> -> exact_fields(rest, remaining - 1)
    <<_, rest:bytes>> -> exact_fields(rest, remaining)
    _ -> remaining == 0
  }
}

fn callback(
  operation: Operation,
  request: Request,
  call_id: Option(String),
) -> Result(Outcome, Refusal) {
  let fields = case request.body {
    None -> []
    Some(body) -> [#("body", json.string(body))]
  }
  let fields = case call_id {
    None -> fields
    Some(id) -> [#("call_id", json.string(id)), ..fields]
  }
  operation.keyed(operation, "keyed-get", [
    #("key", json.string(request.key)),
    #("host", json.string(request.host)),
    #("method", json.string(request.method)),
    #("path", json.string(request.path)),
    ..fields
  ])
  |> reply(approval_aware: option.is_some(call_id))
}

const unknown = sandbox.Unavailable("keyed GET outcome unknown")

fn reply(
  response: Result(#(Int, BitArray), ffi.HttpFailure),
  approval_aware approval_aware: Bool,
) -> Result(Outcome, Refusal) {
  case response, approval_aware {
    Ok(#(200, <<status:bytes-size(3), rest:bytes>>)), _ ->
      case answered(status, rest) {
        Ok(text) ->
          Ok(Answered(sandbox.Output(text, 0, sandbox.Exited, sandbox.Whole)))
        Error(BadAnswer) -> Error(unknown)
      }
    Ok(#(202, <<>>)), True -> Ok(Pending)
    Ok(#(status, _)), True if status >= 400 && status < 500 ->
      Error(sandbox.InvalidCommand)
    Ok(#(401, _)), _ | Ok(#(403, _)), _ | Ok(#(409, _)), _ | Ok(#(422, _)), _ ->
      Error(sandbox.InvalidCommand)
    _, _ -> Error(unknown)
  }
}

/// The status, and on a line of its own the fields that the hub let through.
fn answered(status: BitArray, rest: BitArray) -> Result(String, BadAnswer) {
  use status <- result.try(
    bit_array.to_string(status) |> result.replace_error(BadAnswer),
  )
  use code <- result.try(int.parse(status) |> result.replace_error(BadAnswer))
  use <- bool.guard(code < 200 || code > 599, Error(BadAnswer))
  case rest {
    <<>> -> Ok(status)
    <<"\n", body:bytes>> -> {
      use <- bool.guard(
        bit_array.byte_size(body) > answer_limit,
        Error(BadAnswer),
      )
      use _ <- result.try(
        json.parse_bits(body, decode.dynamic)
        |> result.replace_error(BadAnswer),
      )
      bit_array.to_string(body)
      |> result.map(fn(text) { status <> "\n" <> text })
      |> result.replace_error(BadAnswer)
    }
    _ -> Error(BadAnswer)
  }
}

type BadAnswer {
  BadAnswer
}

const answer_limit = 8192

/// A driver error may contain command output. Keep only its category so
/// admission still observes an uncertain outcome without logging the text.
fn refused(refusal: Refusal) -> Refusal {
  wisp.log_warning("sandbox keyed GET refused")
  case refusal {
    sandbox.Unavailable(_) ->
      sandbox.Unavailable("keyed command outcome unknown")
    sandbox.Failed(_) -> sandbox.Failed("producer failed")
    sandbox.InvalidCommand
    | sandbox.InvalidName
    | sandbox.NotRunning
    | sandbox.NotReady
    | sandbox.UnknownImage
    | sandbox.UnknownSize
    | sandbox.OtherImage
    | sandbox.OtherSize -> refusal
  }
}
