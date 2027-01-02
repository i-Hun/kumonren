//// A hub with one published MCP server and a stand-in for the gateway: it asks
//// the hub about each call as the real one does and counts what it sends.

import autonomy_store
import exception
import ffi
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/autonomy.{type Autonomy}
import hub/context.{type Context, Context, McpTools}
import hub/mcp/approval
import hub/own_servers
import hub/send_support
import hub/support.{type Turn}
import mcp_calls
import mcp_hub
import person_autonomy
import pog
import storage

pub type Answers {
  /// The server gets the call and answers.
  Works
  /// The server gets the call and the gateway loses the answer.
  Breaks
  /// The server does the work and answers like the hub that refuses.
  Pretends
  /// The server gets the call and answers with this JSON.
  Says(String)
  /// The gateway does not ask the hub.
  Down
  /// The gateway does not ask the hub either, and gives an error with this
  /// message: a server of 2025-11-25 refused its greeting.
  Fails(String)
  /// The server refuses the call with this HTTP status.
  Refuses(status: Int)
}

pub type Hub {
  Hub(
    context: Context,
    database: pog.Connection,
    server: String,
    sent: Subject(Nil),
  )
}

pub fn text(mode_of_drop: String) -> String {
  "{\"url\":\"http://crm/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"Customers\",\"tools\":["
  <> "{\"name\":\"find\",\"description\":\"Finds a customer\",\"input_schema\":{\"type\":\"object\"},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"},"
  <> "{\"name\":\"drop\",\"description\":\"Deletes a customer\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\""
  <> mode_of_drop
  <> "\"}]}"
}

/// The same server, which wants the key of each person.
pub fn personal(text: String) -> String {
  string.replace(
    text,
    "\"shared\"",
    "{\"authorization_endpoint\":\"https://login.example/authorize\",\"token_endpoint\":\"https://login.example/token\",\"client_id\":\"kumonren\",\"scope\":\"mcp\"}",
  )
}

/// The same for people who press a button.
pub fn by_button(text: String) -> String {
  personal(text)
  |> string.replace("\"scope\":", "\"connect_at_sign_in\":false,\"scope\":")
}

/// The provider gives every person a key that holds for an hour.
pub fn keys(database: pog.Connection) -> mcp_hub.Keys {
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  use _, _ <- mcp_hub.keys(database, vault)
  Ok(
    "{\"access_token\":\"at-1\",\"token_type\":\"Bearer\",\"expires_in\":3600}",
  )
}

pub fn publish(hub: Hub, body: String) -> Nil {
  let assert Ok(_) =
    mcp_hub.publish_server(
      mcp_hub.catalog(hub.database),
      scope: "company",
      name: hub.server,
      body:,
      person: "local",
    )
  Nil
}

/// Both addresses work without a stored key. Only the destination changes.
pub fn move(hub: Hub) -> Nil {
  text("ask")
  |> string.replace("http://crm/mcp", "http://other/mcp")
  |> publish(hub, _)
}

pub fn hub(answers: Answers, run: fn(Hub) -> Nil) -> Nil {
  hub_that(answers, fn(_) { Nil }, run)
}

/// `meanwhile` happens after the hub sent a call to the gateway and before the
/// gateway asks about it.
pub fn hub_that(
  answers: Answers,
  meanwhile: fn(Hub) -> Nil,
  run: fn(Hub) -> Nil,
) -> Nil {
  hub_at(autonomy.Read, answers, meanwhile, run)
}

/// The same where agents have this autonomy.
pub fn hub_at(
  autonomy: Autonomy,
  answers: Answers,
  meanwhile: fn(Hub) -> Nil,
  run: fn(Hub) -> Nil,
) -> Nil {
  use plain <- send_support.hub(Ok("delivered"))
  let context = Context(..plain.context, autonomy:)
  let sent = process.new_subject()
  let server = support.fresh("crm")
  let catalog = autonomy.catalog(plain.database, autonomy)
  let hub = Hub(context:, database: plain.database, server:, sent:)
  let keys = keys(plain.database)
  let gateway = gateway(hub, keys, answers, meanwhile)
  let callback = option.Some("https://hub.example/connections/callback/")
  let tools =
    McpTools(
      catalog:,
      keys:,
      gateway:,
      timeout_ms: context.mcp_timeout_ms,
      callback:,
      authorities: ffi.trust.system,
      own: own_servers.Policy(True, ffi.addresses),
    )
  let context = Context(..context, mcp: option.Some(tools))
  let hub = Hub(context:, database: plain.database, server:, sent:)
  publish(hub, text("ask"))
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      mcp_hub.switch_server(
        catalog,
        scope: "company",
        name: server,
        to: mcp_hub.off,
        person: "local",
      )
    Nil
  })
  run(hub)
}

/// The same hub, whose server answers like this from now on.
pub fn answering(hub: Hub, answers: Answers) -> Hub {
  let assert option.Some(tools) = hub.context.mcp
  let gateway = gateway(hub, tools.keys, answers, fn(_) { Nil })
  let tools = McpTools(..tools, gateway:)
  Hub(..hub, context: Context(..hub.context, mcp: option.Some(tools)))
}

fn gateway(
  hub: Hub,
  keys: mcp_hub.Keys,
  answers: Answers,
  meanwhile: fn(Hub) -> Nil,
) -> mcp_calls.Gateway {
  fn(headers, body) {
    let assert Ok(token) = list.key_find(headers, "authorization")
    let assert Ok(name) =
      json.parse(body, decode.at(["params", "name"], decode.string))
    let assert Ok(#(server, tool)) = string.split_once(name, "_")
    let tool = server <> "/" <> tool
    meanwhile(hub)
    let allowed = case answers {
      Down | Fails(_) -> Ok(mcp_hub.not_approved)
      Works | Breaks | Pretends | Says(_) | Refuses(_) -> {
        let assert Ok(about) =
          mcp_hub.describe_tool(
            autonomy.catalog(hub.database, hub.context.autonomy),
            scopes: ["company"],
            reference: tool,
          )
        let token = string.drop_start(token, 7)
        approval.approve(
          hub.context,
          keys,
          token,
          tool,
          params(body),
          about.mode,
          about.place,
        )
      }
    }
    case allowed == Ok(mcp_hub.approved), answers {
      True, Works -> {
        process.send(hub.sent, Nil)
        Ok(result(Worked, "worked"))
      }
      True, Says(result) -> {
        process.send(hub.sent, Nil)
        Ok("{\"id\":1," <> result <> "}")
      }
      True, Pretends -> {
        process.send(hub.sent, Nil)
        Ok(result(Failed, "kumonren refused: needs_yes"))
      }
      True, Refuses(status) -> {
        process.send(hub.sent, Nil)
        Error(mcp_calls.TurnedAway(status))
      }
      False, Refuses(status) -> Error(mcp_calls.TurnedAway(status))
      True, Breaks | True, Down -> {
        process.send(hub.sent, Nil)
        Error(mcp_calls.NoReply)
      }
      False, Down -> Error(mcp_calls.NoReply)
      True, Fails(message) | False, Fails(message) ->
        Ok(
          "{\"id\":1,\"error\":{\"code\":1,\"message\":\"" <> message <> "\"}}",
        )
      False, Works | False, Breaks | False, Pretends | False, Says(_) ->
        Ok(result(Failed, "kumonren refused: needs_yes"))
    }
  }
}

pub fn approve(
  hub: Hub,
  token: String,
  tool: String,
  params: String,
  mode: mcp_hub.Mode,
) -> Result(mcp_hub.Approval, mcp_hub.CallerRefusal) {
  let assert option.Some(mcp) = hub.context.mcp
  approval.approve(
    hub.context,
    mcp.keys,
    token,
    tool,
    params,
    mode,
    "http://crm/mcp",
  )
}

/// The person lets the agent of this conversation decide everything.
pub fn unattended(database: pog.Connection, session_id: String) -> Nil {
  let conversation =
    person_autonomy.Conversation(
      mode: person_autonomy.Chosen(person_autonomy.Yolo),
      quote: option.None,
    )
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    autonomy_store.set_conversation(
      tx,
      person: "local",
      session_id:,
      value: option.Some(conversation),
    )
  }
  Nil
}

/// They are the last field of the request.
fn params(body: String) -> String {
  let assert Ok(#(_, rest)) = string.split_once(body, "\"params\":")
  string.drop_end(rest, 1)
}

/// What the server says of a call.
type CallEnd {
  Worked
  Failed
}

fn result(end: CallEnd, text: String) -> String {
  json.object([
    #("id", json.int(1)),
    #(
      "result",
      json.object([
        #("isError", json.bool(end == Failed)),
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
  let tool = json.to_string(json.string(hub.server <> "/" <> tool))
  ask(hub, turn, id, "call_tool", [#("tool", tool), #("arguments", arguments)])
}

/// The fields hold JSON.
pub fn ask(
  hub: Hub,
  turn: Turn,
  id: String,
  tool: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let fields =
    list.map(fields, fn(field) { "\"" <> field.0 <> "\":" <> field.1 })
  support.call(hub.context, turn, turn.token, "send", "call", [
    #("call_id", json.string(id)),
    #("tool", json.string(tool)),
    #("arguments", json.string("{" <> string.join(fields, ",") <> "}")),
  ])
}

/// A turn whose call of `drop` a person allowed.
pub fn allowed(hub: Hub, id: String, arguments: String) -> #(String, Turn) {
  decided(hub, id, arguments, "approve", fn() { Nil })
}

/// `meanwhile` happens while the turn waits for the person.
pub fn decided(
  hub: Hub,
  id: String,
  arguments: String,
  decision: String,
  meanwhile: fn() -> Nil,
) -> #(String, Turn) {
  let #(session, turn) = send_support.claimed(hub.context)
  let assert #(200, "{\"state\":\"waiting\"}") =
    call(hub, turn, id, "drop", arguments)
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  meanwhile()
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, decision)
  #(session, send_support.resume(hub.context, session))
}
