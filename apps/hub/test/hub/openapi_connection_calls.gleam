//// The calls of the operations on keys of persons: success and each error.

import gleam/http.{type Method, Delete, Get, Post}
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support.{Works}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import wisp.{type Request}
import wisp/simulate

pub fn connection_operation(of: Operation) -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.text("ask")
  |> tools_support.personal
  |> tools_support.publish(hub, _)
  case of.method, of.path {
    Post, "/api/v1/login/accounts" -> {
      let #(context, browser, _) =
        api_session_support.company(hub.context, "Ada")
      let request = api_session_support.ask(browser, Post, of.path)
      let signed = api_session_support.with_key(request, browser.form_key)
      let token =
        simulate.header(
          request,
          "authorization",
          "Bearer " <> support.access_token,
        )
      let other = [
        openapi_calls.expect(context, of, 403, request),
        openapi_calls.expect(context, of, 409, token),
      ]
      assert answers(of, context, signed, other) == "{\"address\":\"/app/\"}"
    }
    Get, "/api/v1/connections" -> {
      let request = openapi_calls.get("/api/v1/connections")
      let shown = answers(of, hub.context, request, [])
      assert string.contains(
        shown,
        "{\"server\":\""
          <> hub.server
          <> "\",\"description\":\"Customers\",\"connected\":false,\"at_sign_in\":false}",
      )
    }
    Post, "/api/v1/connections/{server}" -> {
      let request = change(Post, hub.server)
      let foreign =
        api_session_support.without_form_key(hub.context, request)
        |> openapi_calls.expect(hub.context, of, 403, _)
      let unknown =
        openapi_calls.expect(hub.context, of, 404, change(Post, "nobody"))
      let assert Some(tools) = hub.context.mcp
      let mcp = Some(McpTools(..tools, callback: None))
      let nowhere =
        Context(..hub.context, mcp:)
        |> openapi_calls.expect(of, 409, request)
      let shown = answers(of, hub.context, request, [foreign, unknown, nowhere])
      assert string.starts_with(
        shown,
        "{\"address\":\"https://login.example/authorize?",
      )
    }
    Delete, "/api/v1/connections/{server}" -> {
      let request = change(Delete, hub.server)
      let foreign =
        api_session_support.without_form_key(hub.context, request)
        |> openapi_calls.expect(hub.context, of, 403, _)
      assert answers(of, hub.context, request, [foreign])
        == "{\"connected\":false}"
    }
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn change(method: Method, server: String) -> Request {
  simulate.request(method, "/api/v1/connections/" <> server)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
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

/// The keys are in the database of this hub too.
fn with_keys_of(context: Context) -> Context {
  let assert Some(tools) = context.mcp
  let keys = tools_support.keys(context.database)
  Context(..context, mcp: Some(McpTools(..tools, keys:)))
}
