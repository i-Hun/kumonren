//// Local media messages. The worker never supplies a person or user ID.

import ffi_worker
import gleam/bit_array
import gleam/bool
import gleam/erlang/port.{type Port}
import gleam/json
import gleam/result
import hub/mattermost/calls/api
import hub/mattermost/calls/exchange.{type Call}

pub type Event {
  Ready(session: String)
  Heard(session: String, wav: BitArray)
  Played
  Closed
  Invalid
}

pub fn start(path: String, call: Call) -> Result(Port, ffi_worker.Unavailable) {
  use port <- result.try(ffi_worker.open(path))
  let command =
    json.object([
      #("URL", json.string(call.server.url)),
      #("Token", json.string(call.server.token)),
      #("Room", json.string(call.room)),
      #("Call", json.string(call.id)),
      #("Requester", json.string(call.requester)),
    ])
    |> json.to_string
  use _ <- result.map(ffi_worker.send(port, <<"J":utf8, command:utf8>>))
  port
}

pub fn allow(
  port: Port,
  sessions: List(String),
) -> Result(Nil, ffi_worker.Unavailable) {
  let body = json.array(sessions, json.string) |> json.to_string
  ffi_worker.send(port, <<"P":utf8, body:utf8>>)
}

pub fn play(
  port: Port,
  session: String,
  sound: BitArray,
) -> Result(Nil, ffi_worker.Unavailable) {
  ffi_worker.send(port, <<"S":utf8, session:utf8, sound:bits>>)
}

pub fn leave(port: Port) -> Nil {
  let _ = ffi_worker.send(port, <<"Q":utf8>>)
  Nil
}

pub fn decode(event: ffi_worker.Event) -> Event {
  case event {
    ffi_worker.Exited -> Closed
    ffi_worker.Data(<<"D":utf8>>) -> Played
    ffi_worker.Data(<<"R":utf8, id:bytes-size(26)>>) -> {
      case session_id(id) {
        Ok(id) -> Ready(id)
        Error(_) -> Invalid
      }
    }
    ffi_worker.Data(<<"A":utf8, id:bytes-size(26), audio:bits>>) -> {
      case session_id(id), valid_audio(audio) {
        Ok(id), True -> Heard(id, audio)
        _, _ -> Invalid
      }
    }
    ffi_worker.Data(_) -> Invalid
  }
}

type BadSession {
  BadSession
}

fn session_id(id: BitArray) -> Result(String, BadSession) {
  use id <- result.try(
    bit_array.to_string(id) |> result.replace_error(BadSession),
  )
  use <- bool.guard(!api.valid_id(id), Error(BadSession))
  Ok(id)
}

fn valid_audio(audio: BitArray) -> Bool {
  case audio {
    <<
      "RIFF":utf8,
      total:little-32,
      "WAVEfmt ":utf8,
      16:little-32,
      1:little-16,
      1:little-16,
      16_000:little-32,
      32_000:little-32,
      2:little-16,
      16:little-16,
      "data":utf8,
      size:little-32,
      pcm:bits,
    >> ->
      size <= 384_000
      && size >= 6400
      && size % 2 == 0
      && size + 36 == total
      && size == bit_array.byte_size(pcm)
    _ -> False
  }
}
