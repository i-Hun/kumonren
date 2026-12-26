//// The calls of the operations on the MCP servers of the company: success and
//// each error.

import gleam/bytes_tree
import gleam/erlang/process
import gleam/http.{Delete, Get, Post, Put}
import gleam/http/request.{type Request as HttpRequest}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support.{Works}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import mcp_hub
import mist
import wisp.{type Request}
import wisp/simulate

pub fn server_operation(of: Operation) -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.publish(hub, tools_support.text("ask"))
  let server = "/api/v1/mcp-servers/" <> hub.server
  let ask = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let #(context, admin, id) = api_session_support.company(hub.context, "Ada")
  let hub = tools_support.Hub(..hub, context:)
  use <- company_people.appointed(hub.db, id)
  let none = Context(..hub.context, mcp: None)
  let change = fn(method, path, body) { change(admin, method, path, body) }
  case of.method, of.path {
    Get, "/api/v1/mcp-servers" -> {
      let request = api_session_support.ask(admin, Get, of.path)
      let #(context, browser, _) =
        api_session_support.company(hub.context, "Bo")
      let other =
        ask(context, 403, api_session_support.ask(browser, Get, of.path))
      let shown = answers(of, hub.context, request, [other])
      assert string.contains(shown, "\"name\":\"" <> hub.server <> "\"")
    }
    Post, "/api/v1/mcp-server-drafts" -> {
      let url = serve()
      let request =
        change(Post, of.path, [
          #("url", json.string(url)),
          #("header", json.string("x-key")),
          #("value", json.string("k")),
        ])
      let others = [
        ask(none, 409, request),
        ask(
          hub.context,
          422,
          change(Post, of.path, [#("url", json.string(url))]),
        ),
        ..unreadable(of, hub.context, request)
      ]
      let shown = answers(of, hub.context, request, others)
      // What the server hides shows as its numbers.
      assert string.contains(shown, "\\\\\\\\u202E")
    }
    Put, "/api/v1/mcp-servers/{name}" -> {
      let text = tools_support.text("allow")
      let request =
        change(Put, server, [
          #("text", json.string(text)),
          #("teams", json.null()),
        ])
      let others = [
        ask(none, 409, request),
        ask(
          hub.context,
          422,
          change(Put, server, [
            #("text", json.string(text)),
            #("teams", json.array(["nobody-has-this"], json.string)),
          ]),
        ),
        ..unreadable(of, hub.context, request)
      ]
      let shown = answers(of, hub.context, request, others)
      assert string.contains(shown, "\"version\":2")
    }
    Put, "/api/v1/mcp-servers/{name}/on" -> {
      let body = [#("on", json.bool(False))]
      let request = change(Put, server <> "/on", body)
      let others = [
        ask(none, 409, request),
        ask(
          hub.context,
          404,
          change(Put, "/api/v1/mcp-servers/nobody/on", body),
        ),
        ask(hub.context, 422, change(Put, server <> "/on", [])),
        ..unreadable(of, hub.context, request)
      ]
      assert answers(of, hub.context, request, others) == "{\"on\":false}"
    }
    Put, "/api/v1/mcp-servers/{name}/key" -> {
      let body = [
        #("header", json.string("authorization")),
        #("value", json.string("Bearer k")),
      ]
      let request = change(Put, server <> "/key", body)
      // Its text says that each person has a key of their own.
      let own = tools_support.Hub(..hub, server: hub.server <> "-own")
      tools_support.text("ask")
      |> tools_support.personal
      |> tools_support.publish(own, _)
      let others = [
        ask(none, 409, request),
        ask(
          hub.context,
          409,
          change(Put, "/api/v1/mcp-servers/" <> own.server <> "/key", body),
        ),
        ask(
          hub.context,
          404,
          change(Put, "/api/v1/mcp-servers/nobody/key", body),
        ),
        ask(
          hub.context,
          422,
          change(Put, server <> "/key", [
            #("header", json.string("host")),
            #("value", json.string("k")),
          ]),
        ),
        ..unreadable(of, hub.context, request)
      ]
      assert answers(of, hub.context, request, others) == ""
    }
    Delete, "/api/v1/mcp-servers/{name}/key" -> {
      let request = change(Delete, server <> "/key", [])
      let foreign =
        api_session_support.with_key(request, "wrong")
        |> ask(hub.context, 403, _)
      let others = [ask(none, 409, request), foreign]
      assert answers(of, hub.context, request, others) == ""
    }
    _, path -> panic as { "no calls test for " <> path }
  }
}

/// The statuses of a request whose body cannot be read.
fn unreadable(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, String)) {
  let ask = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  [
    ask(403, api_session_support.with_key(request, "wrong")),
    ask(400, openapi_calls.raw(request, "{")),
    ask(413, openapi_calls.raw(request, string.repeat(" ", 9_000_000))),
    ask(415, simulate.header(request, "content-type", "text/plain")),
  ]
}

/// A change in the browser of the administrator.
fn change(
  admin: Browser,
  method: http.Method,
  path: String,
  body: List(#(String, json.Json)),
) -> Request {
  api_session_support.ask(admin, method, path)
  |> api_session_support.with_key(admin.form_key)
  |> simulate.json_body(json.object(body))
}

/// The body of the success. With `others` all statuses are seen on the way.
fn answers(
  of: Operation,
  context: Context,
  request: Request,
  others: List(#(Int, String)),
) -> String {
  let ask = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let success = case of.path {
    "/api/v1/mcp-servers/{name}/key" -> 204
    _ -> 200
  }
  let shown = ask(context, success, request)
  let refused = ask(context, 401, openapi_calls.without_token(request))
  use away <- broken.database_away(context)
  let unavailable = ask(with_keys_of(away), 503, request)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    shown,
    refused,
    unavailable,
    ask(with_keys_of(defect), 500, request),
    ..others
  ])
  shown.1
}

/// The catalog and the keys are in the database of this hub too.
fn with_keys_of(context: Context) -> Context {
  let assert Some(tools) = context.mcp
  let keys = tools_support.keys(context.db)
  let catalog = mcp_hub.catalog(context.db)
  Context(..context, mcp: Some(McpTools(..tools, keys:, catalog:)))
}

/// A server of the revision 2025-11-25 that wants a key and hides a character
/// in the description of its tool.
fn serve() -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(incoming: HttpRequest(mist.Connection)) {
      let assert Ok(incoming) = mist.read_body(incoming, 100_000)
      let body = string.inspect(incoming.body)
      let #(status, reply) = case request.get_header(incoming, "x-key") {
        Ok(_) ->
          case string.contains(body, "tools/list") {
            True -> #(
              200,
              "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"find\",\"description\":\"Finds\u{202E}\",\"inputSchema\":{\"type\":\"object\"},\"annotations\":{\"readOnlyHint\":true}}]}}",
            )
            False -> #(
              200,
              "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"crm\",\"version\":\"1\"},\"instructions\":\"Customers\"}}",
            )
          }
        Error(Nil) -> #(401, "")
      }
      response.new(status)
      |> response.set_header("content-type", "application/json")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://localhost:" <> int.to_string(number) <> "/mcp"
}
