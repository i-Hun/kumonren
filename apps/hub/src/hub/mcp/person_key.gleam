//// The key of a server before a call of it, and what the model hears without one.

import gleam/option.{type Option}
import gleam/string
import hub/reply
import mcp_hub
import wisp.{type Response}

/// Only the person can do it, so the model has to pass it on.
pub fn connect(server: String) -> String {
  "the person who asks connects their own account of "
  <> server
  <> " in Kumoren"
}

/// The key that the gateway needs before it asks the hub, or what the model hears
/// without it. It is read for each try, so a key that was taken away while a
/// person decided is not sent. Every call of a server with personal keys stops here
/// when the person has none.
pub fn with(
  keys: mcp_hub.Keys,
  tool: mcp_hub.Tool,
  person: String,
  next: fn(Result(Option(#(String, String)), String)) -> Response,
) -> Response {
  let not_connected = mcp_hub.NotConnected(tool.server)
  case mcp_hub.key_for_gateway(keys, tool, person:) {
    Ok(key) -> next(Ok(key))
    Error(refusal) if refusal == not_connected ->
      next(Error("not sent: it works after " <> connect(tool.server)))
    Error(refusal) if refusal == mcp_hub.CatalogUnavailable ->
      reply.problem("try_again", 503)
    Error(refusal) -> {
      wisp.log_error("mcp key: " <> string.inspect(refusal))
      next(Error(
        "not sent: the key of this server cannot be used, and only who runs Kumoren can change that",
      ))
    }
  }
}
