//// What comes back over HTTP, from the hub and from the launcher.

import ffi
import gleam/bit_array
import gleam/result

/// No reply that could be read, so the outcome of the request is unknown.
pub type NoReply {
  Unanswered(ffi.HttpFailure)
  NotText
}

/// Status and body.
pub type Reply =
  Result(#(Int, String), NoReply)

/// Any status is a reply. Only a body that is no text is not.
pub fn read(received: Result(ffi.HttpReply, ffi.HttpFailure)) -> Reply {
  use #(status, _, body) <- result.try(received |> result.map_error(Unanswered))
  bit_array.to_string(body)
  |> result.map(fn(text) { #(status, text) })
  |> result.replace_error(NotText)
}
