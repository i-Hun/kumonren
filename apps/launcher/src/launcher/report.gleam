//// Tells the hub what was decided about a connection of a sandbox, for its
//// action log. The names of hosts are all that goes there, never a command.

import ffi
import gleam/bit_array
import gleam/json
import launcher/protocol

const timeout_ms = 2000

/// Why the hub did not take a report. It is made again.
pub type Failure {
  NotReached
  Refused(status: Int)
}

pub fn refused(
  hub_url: String,
  token: String,
  sandbox: String,
  host: String,
) -> Result(Nil, Failure) {
  send(hub_url, token, "denied", sandbox, host)
}

pub fn passed(
  hub_url: String,
  token: String,
  sandbox: String,
  host: String,
) -> Result(Nil, Failure) {
  send(hub_url, token, "allowed", sandbox, host)
}

fn send(
  hub_url: String,
  token: String,
  decision: String,
  sandbox: String,
  host: String,
) -> Result(Nil, Failure) {
  let body =
    json.object([
      #("sandbox", json.string(sandbox)),
      #("host", json.string(host)),
    ])
  let reply =
    ffi.http_post(
      url: hub_url <> "/internal/v1/sandbox-operations/" <> decision,
      headers: [
        #("authorization", "Bearer " <> token),
        #("connection", "close"),
        protocol.header,
      ],
      content_type: "application/json",
      body: body |> json.to_string |> bit_array.from_string,
      timeout_ms:,
    )
  case reply {
    Ok(#(204, _, _)) -> Ok(Nil)
    Ok(#(status, _, _)) -> Error(Refused(status))
    Error(_) -> Error(NotReached)
  }
}
