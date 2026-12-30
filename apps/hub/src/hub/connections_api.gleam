//// The servers that want a key of each person, in the public API, and the way
//// back from the provider that gives it. A key itself never comes out.

import gleam/http.{Get}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie
import hub/connect_run
import hub/context.{type Context, McpTools}
import hub/cookies
import hub/mcp_server_draft
import hub/reply
import hub/sign_in
import mcp_hub
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

const cookie_name = "kumonren_connect"

/// Time to sign in at the provider.
const attempt_seconds = 600

/// Those that the person may use, by name, and those that have a key of theirs.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case context.mcp {
    None -> shown([])
    Some(mcp) -> {
      use scopes <- known(scopes(context, person))
      let report = fn(problem) { wisp.log_error("mcp catalog: " <> problem) }
      use connections <- known(mcp_hub.list_connections(
        mcp.catalog,
        mcp.keys,
        scopes,
        person.id,
        report,
      ))
      list.map(connections, fn(connection) {
        json.object([
          #("server", json.string(connection.server)),
          #("description", json.string(connection.description)),
          #("connected", json.bool(connection.connected)),
          // Only a company has a sign-in that leads through the providers.
          #(
            "at_sign_in",
            json.bool(connection.at_sign_in && option.is_some(context.company)),
          ),
        ])
      })
      |> shown
    }
  }
}

/// Begins the sign-in at the provider of a server. The browser goes to `address`,
/// and the cookie of this answer lets only this browser come back.
pub fn begin(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case context.mcp {
    None -> reply.problem("unknown_server", 404)
    Some(McpTools(callback: None, ..)) ->
      reply.problem("no_public_address", 409)
    Some(McpTools(callback: Some(callback), catalog:, ..)) -> {
      let server = string.concat(values)
      use scopes <- known(scopes(context, person))
      use begun <- known(mcp_hub.begin_person_sign_in(
        catalog,
        scopes,
        server,
        person.id,
        callback <> server,
      ))
      case begun {
        None -> reply.problem("unknown_server", 404)
        Some(#(attempt, address)) ->
          reply.ok([#("address", json.string(address))], 200)
          // The person chose this one, so the way back ends at the page.
          |> connect_run.clear(request, context)
          |> keep(request, context, attempt)
      }
    }
  }
}

/// The browser comes back from the provider. The page of the connections says how
/// it ended, or the next server follows when the hub began by itself.
pub fn finish(request: Request, context: Context, server: String) -> Response {
  use <- wisp.require_method(request, Get)
  use visit <- sign_in.require_visit(request, context)
  case mcp_server_draft.came_back(request, context, server, visit.person) {
    Some(response) -> response
    None -> connected(request, context, server, visit.person)
  }
}

/// The way back of a person who connects their own account.
fn connected(
  request: Request,
  context: Context,
  server: String,
  person: Person,
) -> Response {
  let query = wisp.get_query(request)
  let returned = {
    use attempt <- option.then(
      cookies.signed(request, context, cookie_name)
      |> option.then(attempt_cookie.unstamp),
    )
    use state <- option.map(list.key_find(query, "state") |> option.from_result)
    // Without a code the provider or the person said no.
    let code = list.key_find(query, "code") |> option.from_result
    #(attempt, state, code)
  }
  let run = connect_run.read(request, context)
  let ended = case returned {
    None -> Ok("attempt_refused")
    Some(#(_, _, None)) -> {
      let word = list.key_find(query, "error") |> result.unwrap("")
      wisp.log_warning("connections: " <> server <> " refused" <> plain(word))
      Ok("provider_refused")
    }
    Some(#(attempt, state, Some(code))) -> {
      let asked = case run {
        None -> mcp_hub.by_button
        Some(_) -> mcp_hub.by_sign_in
      }
      exchange(context, server, person, asked, #(attempt, state, code))
    }
  }
  let result = case ended {
    Ok(result) -> result
    Error(storage.Unavailable) -> "try_again"
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) -> {
      wisp.log_error("connections: " <> detail)
      "failed"
    }
  }
  let next = case run {
    Some(_) -> connect_run.path
    None -> "/app/connections?result=" <> result
  }
  wisp.redirect(next) |> put(request, context, "", 0)
}

/// Anybody can write into an address: only a word gets into the log.
fn plain(word: String) -> String {
  let letters = "abcdefghijklmnopqrstuvwxyz_"
  let is_word =
    word != ""
    && string.length(word) <= 40
    && list.all(string.to_graphemes(word), string.contains(letters, _))
  case is_word {
    True -> ": " <> word
    False -> ""
  }
}

fn exchange(
  context: Context,
  server: String,
  person: Person,
  asked: mcp_hub.Asked,
  returned: #(String, String, String),
) -> Result(String, storage.Failure) {
  case context.mcp {
    Some(McpTools(callback: Some(callback), catalog:, keys:, ..)) -> {
      use scopes <- result.try(scopes(context, person))
      use ended <- result.try(mcp_hub.finish_person_sign_in(
        catalog,
        keys,
        scopes,
        server,
        person.id,
        callback <> server,
        asked,
        returned,
      ))
      // Whoever was shut out while the provider answered keeps no key.
      case context.is_active(person.id) == Ok(True) {
        True -> Ok(ended)
        False ->
          mcp_hub.forget_person_keys(context.database, person.id)
          |> result.replace("attempt_refused")
      }
    }
    Some(McpTools(callback: None, ..)) | None -> Ok("attempt_refused")
  }
}

/// Only this browser can come back.
pub fn keep(
  response: Response,
  request: Request,
  context: Context,
  attempt: String,
) -> Response {
  put(response, request, context, attempt, attempt_seconds)
}

fn put(
  response: Response,
  request: Request,
  context: Context,
  attempt: String,
  seconds: Int,
) -> Response {
  let value = attempt_cookie.stamp(attempt, seconds)
  cookies.put(
    response,
    request,
    cookies.users(context),
    cookie_name,
    value,
    seconds,
  )
}

/// The key of the person is gone at once, also from a server that they may no
/// longer use, and no sign-in brings a new one. The same answer when there was
/// none.
pub fn forget(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  // Also without the settings of MCP: the key is stored all the same.
  let server = string.concat(values)
  use _ <- known(mcp_hub.disconnect_person_key(
    context.database,
    server,
    person.id,
  ))
  reply.ok([#("connected", json.bool(False))], 200)
}

/// Whose servers the person may use.
pub fn scopes(
  context: Context,
  person: Person,
) -> Result(List(String), storage.Failure) {
  rights.postgres(context.database)
  |> rights.scopes(person: person.id, action: rights.Use)
  |> result.map_error(fn(refusal) {
    case refusal == rights.TryAgain {
      True -> storage.Unavailable
      False -> storage.Defect("rights: " <> string.inspect(refusal))
    }
  })
}

fn shown(connections: List(Json)) -> Response {
  reply.ok([#("connections", json.preprocessed_array(connections))], 200)
}

fn known(
  result: Result(value, storage.Failure),
  next: fn(value) -> Response,
) -> Response {
  case result {
    Ok(value) -> next(value)
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("connections: " <> detail)
  }
}
