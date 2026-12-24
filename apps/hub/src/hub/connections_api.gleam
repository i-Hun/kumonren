//// The servers that want a key of each person, in the public API. A key itself
//// never comes back out.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context}
import hub/reply
import mcp_hub
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

/// Those that the person may use, by name.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case context.mcp {
    None -> shown([])
    Some(mcp) -> {
      use scopes <- scopes(context, person)
      let report = fn(problem) { wisp.log_error("mcp catalog: " <> problem) }
      case
        mcp_hub.person_keys.list(
          mcp.catalog,
          mcp.keys,
          scopes,
          person.id,
          report,
        )
      {
        Ok(connections) ->
          list.map(connections, fn(connection) {
            json.object([
              #("server", json.string(connection.server)),
              #("description", json.string(connection.description)),
              #("connected", json.bool(connection.connected)),
            ])
          })
          |> shown
        Error(failure) -> failed(failure)
      }
    }
  }
}

/// The key of the person is gone at once, also from a server that they may no
/// longer use. The same answer when there was none.
pub fn disconnect(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let gone = [#("connected", json.bool(False))]
  case context.mcp, values {
    Some(mcp), [server] ->
      case mcp_hub.person_keys.disconnect(mcp.keys, server, person.id) {
        Ok(_) -> reply.ok(gone, 200)
        Error(failure) -> failed(failure)
      }
    _, _ -> reply.ok(gone, 200)
  }
}

fn scopes(
  context: Context,
  person: Person,
  next: fn(List(String)) -> Response,
) -> Response {
  let store = rights.postgres(context.db)
  case rights.scopes(store, person: person.id, action: rights.Use) {
    Ok(scopes) -> next(scopes)
    Error(refusal) if refusal == rights.TryAgain ->
      reply.problem("try_again", 503)
    Error(refusal) -> reply.defect("rights: " <> string.inspect(refusal))
  }
}

fn shown(connections: List(Json)) -> Response {
  reply.ok([#("connections", json.preprocessed_array(connections))], 200)
}

fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(detail) | storage.Defect(detail) ->
      reply.defect("connections: " <> detail)
  }
}
