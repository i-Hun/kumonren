//// The key of a server before a call of it, and what the model hears without one.

import gleam/option.{type Option}
import gleam/string
import hub/reply
import hub/send_reply
import mcp_hub
import wisp.{type Response}

/// Mark only the refused grant for renewal. Never repeat the operation.
pub fn refused(key: mcp_hub.CallKey) -> Nil {
  case key.refused() {
    Ok(Nil) -> Nil
    Error(_) -> wisp.log_error("mcp key: a refused key was not marked old")
  }
}

pub fn hint(not_connected: Option(String)) -> String {
  case not_connected {
    option.None -> ""
    option.Some(server) -> " (works after " <> connect(server) <> ")"
  }
}

/// Only the person can do it, so the model has to pass it on.
fn connect(server: String) -> String {
  "the person who asks connects their own account of "
  <> server
  <> " in Kumonren"
}

/// Why a call of a server cannot carry its key.
pub type NoKey {
  /// The person has given no key of theirs.
  NotConnected(server: String)
  /// It is there and does not open, or its server is broken.
  Unusable
  /// It stays in the secret store of the company, which does not answer.
  StoreAway
}

/// For the model.
pub fn no_key_to_string(why: NoKey) -> String {
  case why {
    NotConnected(server:) -> "not sent: it works after " <> connect(server)
    Unusable ->
      "not sent: the key of this server cannot be used, and only who runs Kumonren can change that"
    StoreAway ->
      "not sent: the secret store that holds the key of this server does not answer, try again later"
  }
}

/// A new list needs every key. A replay needs only connection metadata.
pub fn all(
  keys: mcp_hub.Keys,
  person: String,
  tools: List(#(String, mcp_hub.Tool)),
  next: fn() -> Response,
) -> Response {
  case tools {
    [] -> next()
    [#(_, tool), ..rest] -> {
      use key <- with(keys, tool, person)
      case key {
        Error(why) -> send_reply.done(no_key_to_string(why))
        Ok(_) -> all(keys, person, rest, next)
      }
    }
  }
}

/// The key that the gateway needs before it asks the hub, or why there is none. It
/// is read for each try, so a key that was taken away while a person decided is not
/// sent. Every call of a server with personal keys stops here when the person has
/// none.
pub fn with(
  keys: mcp_hub.Keys,
  tool: mcp_hub.Tool,
  person: String,
  next: fn(Result(mcp_hub.CallKey, NoKey)) -> Response,
) -> Response {
  let not_connected = mcp_hub.NotConnected(tool.server)
  case mcp_hub.key_for_call(keys, tool, person:) {
    Ok(key) -> next(Ok(key))
    Error(refusal) if refusal == not_connected ->
      next(Error(NotConnected(tool.server)))
    Error(refusal) if refusal == mcp_hub.CatalogUnavailable ->
      reply.problem("try_again", 503)
    Error(refusal) if refusal == mcp_hub.SecretStoreUnavailable -> {
      wisp.log_error("mcp key: the secret store does not answer")
      next(Error(StoreAway))
    }
    Error(refusal) -> {
      wisp.log_error("mcp key: " <> string.inspect(refusal))
      next(Error(Unusable))
    }
  }
}
