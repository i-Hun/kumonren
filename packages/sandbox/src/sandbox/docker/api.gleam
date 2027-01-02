//// A small client of the Docker Engine API on its Unix socket. Whoever has the
//// socket owns the computer.

import ffi_local
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

pub type Engine {
  /// `name` tells one Docker from another in the memory of this process.
  Engine(
    name: String,
    send: fn(Request) -> Result(#(Int, BitArray), ffi_local.Failure),
  )
}

/// `method` in small letters, as Erlang has it.
pub type Request {
  Request(
    method: String,
    path: String,
    json: Option(String),
    timeout_ms: Int,
    limit: Int,
  )
}

pub fn over(socket: String) -> Engine {
  use Request(method:, path:, json:, timeout_ms:, limit:) <- Engine(socket)
  let path = version <> path
  ffi_local.request(socket:, method:, path:, json:, timeout_ms:, limit:)
}

/// An answer with any status, a refusal too.
pub type Answer {
  Answer(status: Int, body: String)
}

/// Why there is no answer. Only after `NotAsked` it is sure that Docker did
/// nothing.
pub type Failure {
  NotAsked(detail: String)
  NoAnswer(detail: String)
}

pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    NotAsked(detail:) | NoAnswer(detail:) -> detail
  }
}

/// Why a command gave no result.
pub type ExecFailure {
  /// These two mean that the command did not run.
  NotReached(Failure)
  NotStarted(Answer)
  /// It ran, perhaps not to its end.
  Lost
}

/// Docker 28. An older one refuses the version, and so never makes a network
/// without the option that closes the way to the computer.
const version = "/v1.48"

/// Docker answers a start or a removal when it is done.
const answer_ms = 30_000

/// More than any answer that is read here.
const answer_limit = 16_000_000

pub fn get(engine: Engine, path: String) -> Result(Answer, Failure) {
  call(engine, "get", path, None, answer_ms)
}

/// One object, or none for a step without settings.
pub fn post(
  engine: Engine,
  path: String,
  object: Option(Json),
) -> Result(Answer, Failure) {
  call(engine, "post", path, object, answer_ms)
}

pub fn delete(engine: Engine, path: String) -> Result(Answer, Failure) {
  call(engine, "delete", path, None, answer_ms)
}

/// A download by Docker, which ends when the connection does.
pub fn download(
  engine: Engine,
  path: String,
  timeout_ms timeout_ms: Int,
) -> Result(Answer, Failure) {
  call(engine, "post", path, None, timeout_ms)
}

/// The query that lists the objects with these labels.
pub fn labelled(labels: List(#(String, String))) -> String {
  let labels = list.map(labels, fn(label) { label.0 <> "=" <> label.1 })
  let filters = json.object([#("label", json.array(labels, json.string))])
  "filters=" <> uri.percent_encode(json.to_string(filters))
}

/// Runs a command in the container and returns what it wrote to its standard
/// output. `limit_ms` holds for all of it, `limit_bytes` for the output.
pub fn exec(
  engine: Engine,
  container: String,
  user: String,
  arguments: List(String),
  limit_ms limit_ms: Int,
  limit_bytes limit_bytes: Int,
) -> Result(BitArray, ExecFailure) {
  let command =
    json.object([
      #("AttachStdout", json.bool(True)),
      #("AttachStderr", json.bool(True)),
      #("User", json.string(user)),
      #("Cmd", json.array(arguments, json.string)),
    ])
  use made <- result.try(
    post(engine, "/containers/" <> container <> "/exec", Some(command))
    |> result.map_error(NotReached),
  )
  use id <- result.try(
    json.parse(made.body, decode.at(["Id"], decode.string))
    |> result.replace_error(NotStarted(made)),
  )
  let wait = json.object([#("Detach", json.bool(False))])
  let started =
    engine.send(Request(
      method: "post",
      path: "/exec/" <> id <> "/start",
      json: Some(json.to_string(wait)),
      timeout_ms: limit_ms,
      limit: limit_bytes,
    ))
  case started {
    Ok(#(200, frames)) -> read_frames(frames, <<>>)
    Ok(#(status, body)) -> Error(NotStarted(Answer(status, text(body))))
    Error(ffi_local.NotConnected) -> Error(NotReached(not_connected()))
    Error(ffi_local.TimedOut)
    | Error(ffi_local.Broken)
    | Error(ffi_local.TooLong) -> Error(Lost)
  }
}

/// Docker sends the output in frames: the number of the stream, three zeros, the
/// length of the rest in four bytes. A frame that is cut off has no end.
pub fn read_frames(
  frames: BitArray,
  before: BitArray,
) -> Result(BitArray, ExecFailure) {
  case frames {
    <<>> -> Ok(before)
    <<stream, 0, 0, 0, length:size(32), output:bytes-size(length), rest:bits>> ->
      case stream {
        1 -> read_frames(rest, bit_array.append(before, output))
        _ -> read_frames(rest, before)
      }
    _ -> Error(Lost)
  }
}

fn call(
  engine: Engine,
  method: String,
  path: String,
  object: Option(Json),
  timeout_ms: Int,
) -> Result(Answer, Failure) {
  // Docker wants a body with its type for every POST that may have one.
  let object = case method, object {
    "post", None -> Some("{}")
    _, _ -> option.map(object, json.to_string)
  }
  let answer =
    engine.send(Request(
      method:,
      path:,
      json: object,
      timeout_ms:,
      limit: answer_limit,
    ))
  case answer {
    Ok(#(status, body)) -> Ok(Answer(status, text(body)))
    Error(ffi_local.NotConnected) -> Error(not_connected())
    Error(ffi_local.TimedOut) -> Error(NoAnswer("no answer in time"))
    Error(ffi_local.Broken) -> Error(NoAnswer("connection lost"))
    Error(ffi_local.TooLong) -> Error(NoAnswer("the answer is too long"))
  }
}

fn not_connected() -> Failure {
  NotAsked("its socket takes no connection")
}

fn text(body: BitArray) -> String {
  bit_array.to_string(body) |> result.unwrap("")
}

/// The message of a refusal on one line, without the text of a request.
pub fn message(answer: Answer) -> String {
  let message =
    json.parse(answer.body, decode.at(["message"], decode.string))
    |> result.unwrap("")
  use <- bool.guard(message == "", "no reason given")
  string.replace(message, "\n", " ") |> string.slice(0, 500)
}
