//// The citations of an answer. The engine is not trusted, so the hub takes them
//// from the answer it stores, never from a list beside it.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import mcp_hub

/// An answer is a JSON object with `deltas`, and every delta names at least one
/// citation. Two equal reports have no delta and no citation.
pub fn citations(answer: String) -> Result(List(mcp_hub.Citation), Nil) {
  json.parse(
    from: answer,
    using: decode.at(["deltas"], decode.list(delta_decoder())),
  )
  |> result.replace_error(Nil)
  |> result.map(list.flatten)
}

fn delta_decoder() -> decode.Decoder(List(mcp_hub.Citation)) {
  use citations <- decode.field("citations", decode.list(citation_decoder()))
  case citations {
    [] -> decode.failure(citations, "a citation")
    _ -> decode.success(citations)
  }
}

fn citation_decoder() -> decode.Decoder(mcp_hub.Citation) {
  use document <- decode.field("report", decode.string)
  use pointer <- decode.field("pointer", decode.string)
  use value <- decode.field("value", decode.int)
  decode.success(mcp_hub.Citation(document:, pointer:, value:))
}
