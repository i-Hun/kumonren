//// A hub with one published MCP server and a stand-in for the gateway: it asks
//// the hub about each call as the real one does and counts what it sends.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/context.{type Context, Context, McpTools}
import hub/mcp/approval
import hub/send_support
import hub/support.{type Turn}
import mcp_calls
import mcp_hub
import pog

pub type Answers {
  /// The server gets the call and answers.
  Works
  /// The server gets the call and the gateway loses the answer.
  Breaks
  /// The gateway does not ask the hub.
  Down
}

pub type Hub {
  Hub(context: Context, db: pog.Connection, server: String, sent: Subject(Nil))
}

pub fn text(mode_of_drop: String) -> String {
  "{\"url\":\"http://crm/mcp\",\"protocol\":\"2026-07-28\",\"description\":\"Customers\",\"tools\":["
  <> "{\"name\":\"find\",\"description\":\"Finds a customer\",\"input_schema\":{\"type\":\"object\"},\"mode\":\"allow\"},"
  <> "{\"name\":\"drop\",\"description\":\"Deletes a customer\",\"input_schema\":{},\"mode\":\""
  <> mode_of_drop
  <> "\"}]}"
}

pub fn publish(hub: Hub, body: String) -> Nil {
  let assert Ok(_) =
    mcp_hub.publish_server(
      mcp_hub.catalog(hub.db),
      scope: "company",
      name: hub.server,
      body:,
      person: "local",
    )
  Nil
}

pub fn hub(answers: Answers, run: fn(Hub) -> Nil) -> Nil {
  use plain <- send_support.hub(Ok("delivered"))
  let sent = process.new_subject()
  let server = support.fresh("crm")
  let catalog = mcp_hub.catalog(plain.db)
  let context =
    Context(
      ..plain.context,
      mcp: option.Some(McpTools(
        catalog:,
        gateway: gateway(plain.context, answers, server, sent),
      )),
    )
  let hub = Hub(context:, db: plain.db, server:, sent:)
  publish(hub, text("ask"))
  run(hub)
  let assert Ok(Nil) =
    mcp_hub.switch_server(
      catalog,
      scope: "company",
      name: server,
      enabled: False,
      person: "local",
    )
  Nil
}

fn gateway(
  context: Context,
  answers: Answers,
  server: String,
  sent: Subject(Nil),
) -> mcp_calls.Gateway {
  fn(headers, body) {
    let assert Ok(token) = list.key_find(headers, "authorization")
    let assert Ok(name) =
      json.parse(body, decode.at(["params", "name"], decode.string))
    let tool = string.replace(name, server <> "_", server <> "/")
    let allowed = case string.ends_with(tool, "/drop"), answers {
      _, Down -> Ok(False)
      False, _ -> Ok(True)
      True, _ ->
        approval.approve(
          context,
          string.drop_start(token, 7),
          tool,
          params(body),
        )
    }
    case allowed, answers {
      Ok(True), Works -> {
        process.send(sent, Nil)
        Ok(result(False, "worked"))
      }
      Ok(True), _ -> {
        process.send(sent, Nil)
        Error(Nil)
      }
      _, Down -> Error(Nil)
      _, _ -> Ok(result(True, "kumoren refused: needs_yes"))
    }
  }
}

/// They are the last field of the request.
fn params(body: String) -> String {
  let assert Ok(#(_, rest)) = string.split_once(body, "\"params\":")
  string.drop_end(rest, 1)
}

fn result(failed: Bool, text: String) -> String {
  json.object([
    #("id", json.int(1)),
    #(
      "result",
      json.object([
        #("isError", json.bool(failed)),
        #(
          "content",
          json.array([text], fn(text) {
            json.object([
              #("type", json.string("text")),
              #("text", json.string(text)),
            ])
          }),
        ),
      ]),
    ),
  ])
  |> json.to_string
}

pub fn sends(hub: Hub) -> Int {
  case process.receive(hub.sent, 0) {
    Ok(Nil) -> 1 + sends(hub)
    Error(Nil) -> 0
  }
}

/// `tool` is `find` or `drop`.
pub fn call(
  hub: Hub,
  turn: Turn,
  id: String,
  tool: String,
  arguments: String,
) -> #(Int, String) {
  support.call(hub.context, turn, turn.token, "call-tool", "call", [
    #("call_id", json.string(id)),
    #("tool", json.string(hub.server <> "/" <> tool)),
    #("arguments", json.string(arguments)),
  ])
}

/// A turn whose call of `drop` a person allowed.
pub fn allowed(hub: Hub, id: String, arguments: String) -> #(String, Turn) {
  let #(session, turn) = send_support.claimed(hub.context)
  let assert #(200, "{\"state\":\"waiting\"}") =
    call(hub, turn, id, "drop", arguments)
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, "approve")
  #(session, send_support.resume(hub.context, session))
}
