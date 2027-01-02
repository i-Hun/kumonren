//// The calls of the operations on a person's own MCP servers: success and each
//// error.

import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/context.{type Context, Context, McpTools}
import hub/mcp/private_authority_test as certified
import hub/mcp/tools_support.{Works}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/own_servers
import mcp_hub
import wisp.{type Request}
import wisp/simulate

pub fn own_operation(of: Operation) -> Nil {
  use hub <- tools_support.hub(Works)
  let #(context, person, id) = api_session_support.company(hub.context, "Bo")
  let assert Some(mcp) = context.mcp
  // Every name stands for a public address, and nobody listens there.
  let own = own_servers.Policy(True, fn(_) { [[93, 184, 216, 34]] })
  let context = Context(..context, mcp: Some(McpTools(..mcp, own:)))
  let none = Context(..context, mcp: None)
  let ask = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let closed =
    Context(
      ..context,
      mcp: Some(McpTools(..mcp, own: own_servers.Policy(False, own.resolve))),
    )
  let name = own_servers.name("notes", id)
  let path = "/api/v1/own-tool-servers/notes"
  case of.method, of.path {
    Get, "/api/v1/own-tool-servers" -> {
      let request = api_session_support.ask(person, Get, of.path)
      let shown = answers(of, context, request, [])
      assert string.contains(shown, "\"allowed\":true")
    }
    Put, "/api/v1/own-tool-servers/{name}" -> {
      // No address is an address: refused before anything is asked.
      let add = change(person, path, [#("url", json.string(""))])
      let others = [
        ask(none, 409, add),
        ask(closed, 403, add),
        ask(context, 422, add),
        ..unreadable(of, context, add)
      ]
      use directory <- certified.with_certificates
      let url = certified.address("localhost", certified.serve(directory))
      let context = certified.trusting(context, directory)
      let request = change(person, path, [#("url", json.string(url))])
      let shown = answers(of, context, request, others)
      assert shown == "{\"name\":\"" <> name <> "\"}"
    }
    Put, "/api/v1/own-tool-servers/{name}/on" -> {
      let assert Ok(_) =
        mcp_hub.publish_server(
          mcp.catalog,
          scope: "personal/" <> id,
          name:,
          body: tools_support.text("ask"),
          person: id,
        )
      let path = "/api/v1/own-tool-servers/" <> name <> "/on"
      let request = change(person, path, [#("on", json.bool(False))])
      let others = [
        ask(none, 409, request),
        ask(
          context,
          404,
          change(person, "/api/v1/own-tool-servers/nobody/on", [
            #("on", json.bool(False)),
          ]),
        ),
        ask(closed, 403, change(person, path, [#("on", json.bool(True))])),
        ask(context, 422, change(person, path, [])),
        ..unreadable(of, context, request)
      ]
      assert answers(of, context, request, others) == "{\"on\":false}"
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

fn change(
  person: Browser,
  path: String,
  body: List(#(String, json.Json)),
) -> Request {
  api_session_support.ask(person, Put, path)
  |> api_session_support.with_key(person.form_key)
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
  let shown = ask(context, 200, request)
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

fn with_keys_of(context: Context) -> Context {
  let assert Some(tools) = context.mcp
  let keys = tools_support.keys(context.database)
  let catalog = mcp_hub.catalog(context.database)
  Context(..context, mcp: Some(McpTools(..tools, keys:, catalog:)))
}
