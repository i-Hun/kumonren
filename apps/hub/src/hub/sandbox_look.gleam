//// Administrative reads and looks never change a sandbox's host allowance.

import ffi
import gleam/bit_array
import gleam/dynamic/decode
import gleam/json
import gleam/result

pub type Box {
  Box(url: String, token: String, name: String)
}

pub type Failure {
  OtherStatus(Int)
  NoReply(ffi.HttpFailure)
  InvalidReply
}

pub type Report {
  Report(exit_code: Int, timed_out: Bool, cut: Bool, output: String)
}

pub fn address(box: Box, action: String) -> String {
  box.url <> "/v1/sandboxes/" <> box.name <> action
}

pub fn headers(box: Box) -> List(#(String, String)) {
  [#("authorization", "Bearer " <> box.token), #("connection", "close")]
}

/// How the sandbox runs or ended, read with `report`.
pub fn diagnostics(box: Box, report: decode.Decoder(a)) -> Result(a, Failure) {
  ffi.http_request(
    ffi.HttpGet,
    url: address(box, "/diagnostics"),
    headers: headers(box),
    timeout_ms: 10_000,
  )
  |> parse(report)
}

pub fn state(box: Box) -> Result(String, Failure) {
  let response =
    ffi.http_request(
      ffi.HttpGet,
      url: address(box, ""),
      headers: headers(box),
      timeout_ms: 10_000,
    )
  parse(response, decode.at(["state"], decode.string))
}

pub fn run(
  box: Box,
  command: String,
  seconds: Int,
  timeout_ms: Int,
) -> Result(Report, Failure) {
  let body =
    json.object([
      #("command", json.string(command)),
      #("timeout_seconds", json.int(seconds)),
    ])
    |> json.to_string
    |> bit_array.from_string
  let response =
    ffi.http_post(
      url: address(box, "/looks"),
      headers: headers(box),
      content_type: "application/json",
      body:,
      timeout_ms:,
    )
  let decoder = {
    use exit_code <- decode.field("exit_code", decode.int)
    use timed_out <- decode.field("timed_out", decode.bool)
    use cut <- decode.field("cut", decode.bool)
    use output <- decode.field("output", decode.string)
    decode.success(Report(exit_code:, timed_out:, cut:, output:))
  }
  parse(response, decoder)
}

fn parse(
  response: Result(#(Int, List(#(String, String)), BitArray), ffi.HttpFailure),
  decoder: decode.Decoder(a),
) -> Result(a, Failure) {
  case response {
    Ok(#(200, _, body)) ->
      json.parse_bits(body, decoder) |> result.replace_error(InvalidReply)
    Ok(#(status, _, _)) -> Error(OtherStatus(status))
    Error(failure) -> Error(NoReply(failure))
  }
}
