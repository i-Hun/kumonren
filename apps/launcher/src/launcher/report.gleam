//// Tells the hub what a sandbox was refused, for its action log. The names of
//// hosts are all that goes there, never a command.

import ffi
import gleam/bit_array
import gleam/json

const timeout_ms = 2000

pub fn refused(
  hub_url: String,
  token: String,
  sandbox: String,
  host: String,
) -> Result(Nil, Nil) {
  let body =
    json.object([
      #("sandbox", json.string(sandbox)),
      #("host", json.string(host)),
    ])
  let reply =
    ffi.http_post(
      url: hub_url <> "/internal/v1/sandbox-operations/denied",
      headers: [
        #("authorization", "Bearer " <> token),
        #("connection", "close"),
      ],
      content_type: "application/json",
      body: body |> json.to_string |> bit_array.from_string,
      timeout_ms:,
    )
  case reply {
    Ok(#(204, _, _)) -> Ok(Nil)
    Ok(_) | Error(_) -> Error(Nil)
  }
}
