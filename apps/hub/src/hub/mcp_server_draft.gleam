//// The tools of an MCP server that is not in the catalog yet, read for an
//// administrator. A server that wants each person to sign in is found from its
//// address alone: the hub registers itself at its provider, the
//// administrator signs in there once, and the key that comes back reads the
//// tools and is not kept.

import audit
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/attempt_cookie
import hub/context.{type Context, type McpTools, McpTools}
import hub/cookies
import hub/mcp/operator
import hub/mcp_servers_api
import hub/record
import hub/reply
import mcp_calls
import mcp_hub
import mcp_server_sign_in
import people.{type Person}
import wisp.{type Request, type Response}

/// What the sign-in needs on its way, and what the provider sent back.
const kept_cookie = "kumonren_mcp_sign_in"

const code_cookie = "kumonren_mcp_code"

/// Time to sign in at the provider.
const attempt_seconds = 600

const page = "/app/mcp-servers?sign_in="

/// Asks a server for its tools and gives the text that would offer them. Nothing
/// is kept, the key of this request neither. When the server wants a person to
/// sign in, the answer is the address where the browser does that.
pub fn draft(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let wanted = {
    use url <- decode.field("url", decode.string)
    use name <- decode.optional_field("name", "", decode.string)
    use header <- decode.optional_field("header", "", decode.string)
    use value <- decode.optional_field("value", "", decode.string)
    decode.success(#(url, name, header, value))
  }
  use body <- wisp.require_json(request)
  case decode.run(body, wanted) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(url, name, header, value)) -> {
      use mcp <- mcp_servers_api.drafting(context, person)
      let header = string.lowercase(header)
      let key = case header, value {
        "", "" -> Ok([])
        _, _ ->
          case mcp_hub.valid_header(header) {
            True -> Ok([#(header, value)])
            False -> Error(reply.problem("invalid_header", 422))
          }
      }
      case key {
        Error(refused) -> refused
        Ok(key) -> {
          let authorities = mcp.authorities
          let sign_in = operator.airflows(context.airflow).sign_in(url)
          case mcp_calls.read_server(url:, key:, sign_in:, authorities:) {
            Ok(text) -> reply.ok([#("text", shown(text))], 200)
            Error(problem) -> {
              // Only with nothing to show for itself is there a sign-in to find.
              let may_sign_in =
                key == []
                && sign_in == None
                && mcp_hub.valid_server_name(name)
                && mcp_calls.wants_a_key(problem)
              let why = mcp_calls.server_not_read_to_string(problem)
              case may_sign_in, mcp.callback {
                True, Some(callback) ->
                  begin(
                    request,
                    context,
                    mcp,
                    person,
                    #(name, url, callback <> name),
                    why,
                  )
                True, None ->
                  not_read(
                    why
                    <> "; no sign-in callback is available: set KUMONREN_PUBLIC_URL or KUMONREN_LOCAL_URL",
                  )
                False, _ -> not_read(why)
              }
            }
          }
        }
      }
    }
  }
}

fn begin(
  request: Request,
  context: Context,
  mcp: McpTools,
  person: Person,
  server: #(String, String, String),
  why: String,
) -> Response {
  let #(name, url, redirect_uri) = server
  case mcp_server_sign_in.begin(mcp.keys, name, url, person.id, redirect_uri) {
    Error(failure) ->
      not_read(why <> "; no sign-in could be set up: " <> failure.why)
    Ok(begun) -> {
      record.keep(
        context,
        record.action(
          audit.Person(person.id),
          None,
          "mcp.client_registered",
          name,
          audit.Done,
        ),
      )
      reply.ok([#("sign_in", json.string(begun.address))], 200)
      |> put(request, context, code_cookie, "", 0)
      |> put(request, context, kept_cookie, begun.keep, attempt_seconds)
    }
  }
}

/// The browser comes back to the callback of a server. `None` when it did not
/// leave from here: then a person connects their own account.
pub fn came_back(
  request: Request,
  context: Context,
  server: String,
  person: Person,
) -> Option(Response) {
  let query = wisp.get_query(request)
  let found = fn(name) { list.key_find(query, name) |> option.from_result }
  use kept <- option.then(read(request, context, kept_cookie))
  use state <- option.then(found("state"))
  use answered <- option.map(mcp_server_sign_in.returned(
    kept,
    server,
    person.id,
    state,
    found("iss"),
  ))
  case answered.other_provider, found("code") {
    False, Some(code) ->
      wisp.redirect(page <> "done")
      |> put(request, context, code_cookie, code, attempt_seconds)
    False, None | True, _ ->
      wisp.redirect(page <> "refused")
      |> put(request, context, kept_cookie, "", 0)
  }
}

/// The tools of the server at whose provider the administrator has just signed
/// in. Once: the code of the provider works no second time.
pub fn signed_in(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use mcp <- mcp_servers_api.drafting(context, person)
  let answer = case
    read(request, context, kept_cookie),
    read(request, context, code_cookie),
    mcp
  {
    Some(kept),
      Some(code),
      McpTools(callback: Some(callback), keys:, authorities:, ..)
    ->
      case mcp_server_sign_in.finish(keys, kept, person.id, callback, code) {
        Error(failure) -> not_read(failure.why)
        Ok(found) ->
          case
            mcp_calls.read_server(
              url: found.url,
              key: [found.header],
              sign_in: Some(found.key),
              authorities:,
            )
          {
            Error(problem) ->
              not_read(mcp_calls.server_not_read_to_string(problem))
            Ok(text) ->
              reply.ok(
                [
                  #("name", json.string(found.server)),
                  #("url", json.string(found.url)),
                  #("text", shown(text)),
                ],
                200,
              )
          }
      }
    _, _, McpTools(..) -> reply.problem("no_sign_in", 409)
  }
  answer
  |> put(request, context, kept_cookie, "", 0)
  |> put(request, context, code_cookie, "", 0)
}

/// What a server hides for the model shows here as its numbers.
fn shown(text: String) -> Json {
  json.string(operator.escape_hidden(text, "\\\\u"))
}

fn not_read(problem: String) -> Response {
  reply.ok(
    [
      #("error", json.string("server_not_read")),
      #("problem", json.string(problem)),
    ],
    422,
  )
}

fn read(request: Request, context: Context, cookie: String) -> Option(String) {
  cookies.signed(request, context, cookie)
  |> option.then(attempt_cookie.unstamp)
}

fn put(
  response: Response,
  request: Request,
  context: Context,
  cookie: String,
  value: String,
  seconds: Int,
) -> Response {
  let value = attempt_cookie.stamp(value, seconds)
  cookies.put(response, request, cookies.users(context), cookie, value, seconds)
}
