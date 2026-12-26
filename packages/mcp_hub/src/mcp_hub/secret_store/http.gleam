//// Reads one field of a secret over the HTTP API of HashiCorp Vault, which
//// OpenBao has too. Every read asks the store: a key that changed there is in
//// use at once, and no copy of it stays here.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/result
import mcp_hub/secret_store.{type Failure, type NoToken, Away, Place, Unfit}

/// A person waits, and the gateway has a time limit of its own.
const timeout_ms = 5000

/// Bytes of an answer.
const reply_limit = 100_000

/// `address` has no slash at the end. `token` gives the token of the hub as it
/// is now, or says why there is none.
pub fn reader(
  address: String,
  token: fn() -> Result(String, NoToken),
) -> fn(String) -> Result(String, Failure) {
  fn(text) {
    use Place(path:, field:) <- result.try(secret_store.place(text))
    use token <- result.try(
      token() |> result.map_error(fn(missing) { Unfit(missing.why) }),
    )
    let reply =
      ffi.http_request(
        method: ffi.HttpGet,
        url: address <> "/v1/" <> path,
        headers: [
          #("x-vault-token", token),
          // A proxy of the store may refuse a request without it.
          #("x-vault-request", "true"),
          #("connection", "close"),
        ],
        timeout_ms:,
      )
    case reply {
      Ok(#(status, _, body)) -> read(status, body, path, field)
      Error(ffi.HttpTls) -> Error(Unfit("TLS with the store was refused"))
      Error(ffi.HttpTimeout)
      | Error(ffi.HttpUnreachable)
      | Error(ffi.HttpBroken) -> Error(Away)
    }
  }
}

pub fn read(
  status: Int,
  body: BitArray,
  path: String,
  field: String,
) -> Result(String, Failure) {
  use <- bool.guard(
    bit_array.byte_size(body) > reply_limit,
    Error(Unfit("the answer for " <> path <> " is too long")),
  )
  case status {
    200 ->
      json.parse_bits(body, decode.at(["data", "data", field], decode.string))
      |> result.replace_error(Unfit(path <> " has no text field " <> field))
    403 ->
      Error(Unfit("the store does not let the token of the hub read " <> path))
    404 ->
      Error(Unfit("there is no secret at " <> path <> ", or it was deleted"))
    408 | 429 -> Error(Away)
    // Also a sealed store.
    _ if status >= 500 -> Error(Away)
    _ ->
      Error(Unfit(
        "the store answers " <> int.to_string(status) <> " for " <> path,
      ))
  }
}
