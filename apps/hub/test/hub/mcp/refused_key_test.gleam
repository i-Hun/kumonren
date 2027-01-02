//// A server refuses the key of a person with HTTP 401: the next call gets a new
//// one, and the refused call is not made again.

import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/context.{type Context, Context, McpTools}
import hub/mcp/personal_keys_test
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/send_support
import hub/support.{type Turn}
import mcp_calls
import mcp_hub
import mist
import pog

/// What the provider does with a refresh token.
type Refresh {
  Renews
  Revoked
  /// It never gave one.
  WithoutRefresh
  /// It says that it was asked and answers when the test lets it.
  Holds(Subject(process.Subject(Nil)))
}

/// What the stand-in of the gateway answers over HTTP.
type Reply {
  /// The status of the server behind a call that the gateway admitted.
  Provider(status: Int)
  /// The gateway's own no to the token of the call.
  Ingress
  /// A no of the hub, in an admitted call.
  HubRefused
}

type Stand {
  Stand(
    hub: Hub,
    browser: Browser,
    turn: Turn,
    /// The keys that reached the gateway.
    sent: Subject(String),
    /// Each refresh request at the provider.
    refreshed: Subject(Nil),
  )
}

pub fn the_next_call_renews_a_refused_key_test() -> Nil {
  use stand <- stand(Renews, Provider(401), fn(_) { Nil })
  assert call(stand, "c1") == generic_401
  assert all(stand.sent) == ["at-first"]
  assert all(stand.refreshed) == []
  assert call(stand, "c2") == "worked"
  assert all(stand.sent) == ["at-second"]
  assert all(stand.refreshed) == [Nil]
}

/// The gateway gets this key at its decision, so the call carries its version.
pub fn a_refused_key_of_a_stateless_server_is_renewed_test() -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.text("ask")
  |> tools_support.personal
  |> tools_support.publish(hub, _)
  let refreshed = process.new_subject()
  let versioned = process.new_subject()
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys =
    mcp_hub.keys(hub.database, vault, fn(_, form) {
      case list.key_find(form, "code") {
        Ok(account) -> Ok(grant(account, Renews))
        Error(Nil) -> {
          process.send(refreshed, Nil)
          Ok(grant("second", Renews))
        }
      }
    })
  let assert Some(mcp) = hub.context.mcp
  let first = with_tools(hub, McpTools(..mcp, keys:))
  let browser = api_session_support.sign_in(first.context)
  personal_keys_test.connect(first, browser, "first")
  let #(_, turn) = send_support.claimed(first.context)
  let refusal = serve(Provider(401))
  let gateway = fn(headers, body) {
    let path = ["params", "_meta", "kumonren.dev/key-version"]
    process.send(versioned, json.parse(body, decode.at(path, decode.string)))
    case list.length(all(refreshed)) {
      0 -> refusal(headers, body)
      _ -> mcp.gateway(headers, body)
    }
  }
  let refusing = with_tools(first, McpTools(..mcp, keys:, gateway:))
  let call = fn(hub, id) {
    tools_support.call(hub, turn, id, "find", "{}") |> send_support.content
  }
  assert call(refusing, "c1") == generic_401
  assert all(refreshed) == []
  assert call(first, "c2") == "worked"
  assert all(refreshed) == [Nil]
  let assert [Ok(_)] = all(versioned)
  Nil
}

pub fn a_revoked_grant_asks_the_person_to_connect_again_test() -> Nil {
  use stand <- stand(Revoked, Provider(401), fn(_) { Nil })
  assert call(stand, "c1") == generic_401
  assert call(stand, "c2")
    == "not sent: it works after the person who asks connects their own account of "
    <> stand.hub.server
    <> " in Kumonren"
  assert all(stand.sent) == ["at-first"]
  assert all(stand.refreshed) == [Nil]
}

pub fn a_late_refusal_leaves_a_replacement_key_test() -> Nil {
  let reconnect = fn(stand: Stand) {
    personal_keys_test.connect(stand.hub, stand.browser, "again")
  }
  use stand <- stand(Renews, Provider(401), reconnect)
  assert call(stand, "c1") == generic_401
  assert call(stand, "c2") == "worked"
  assert all(stand.sent) == ["at-first", "at-again"]
  assert all(stand.refreshed) == []
}

pub fn a_late_refusal_leaves_a_renewal_in_progress_test() -> Nil {
  let asked = process.new_subject()
  let done = process.new_subject()
  let claimed = process.new_subject()
  // Meanwhile the key got old, and another call renews it now.
  let renewal = fn(stand: Stand) {
    let #(keys, tool) = keys_and_tool(stand.hub)
    make_old(stand.hub)
    process.spawn(fn() {
      process.send(done, mcp_hub.key_for_gateway(keys, tool, person: "local"))
    })
    let assert Ok(release) = process.receive(asked, 5000)
    process.send(claimed, #(release, row(stand.hub)))
  }
  use stand <- stand(Holds(asked), Provider(401), renewal)
  assert call(stand, "c1") == generic_401
  let assert Ok(#(release, before)) = process.receive(claimed, 0)
  assert before.asked != ""
  assert row(stand.hub) == before
  process.send(release, Nil)
  let assert Ok(Ok(_)) = process.receive(done, 5000)
  assert call(stand, "c2") == "worked"
  assert all(stand.sent) == ["at-first", "at-second"]
  assert all(stand.refreshed) == [Nil]
}

const generic_401 =
  "not done: the answer was HTTP 401 and no result. The server of this tool refused the call: a key that is missing or wrong, too many calls, or a block of this installation's address. Tell the person, so that whoever runs the installation can fix it"

pub fn a_shared_key_gets_the_generic_refusal_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let assert Some(mcp) = hub.context.mcp
  let assert Ok(_) =
    mcp_hub.keep_server_key(
      mcp.catalog,
      mcp.keys,
      "company",
      hub.server,
      "x-key",
      "shared",
      "local",
    )
  let hub = with_tools(hub, McpTools(..mcp, gateway: serve(Provider(401))))
  let #(_, turn) = send_support.claimed(hub.context)
  assert tools_support.call(hub, turn, "c1", "find", "{}")
    |> send_support.content
    == generic_401
}

pub fn a_refused_key_without_a_refresh_token_stays_test() -> Nil {
  unchanged(WithoutRefresh, Provider(401), generic_401)
}

pub fn a_forbidden_call_leaves_the_key_test() -> Nil {
  unchanged(Renews, Provider(403), "not done: the answer was HTTP 403 ")
}

/// The token of the turn says nothing about the key of the person.
pub fn a_no_of_the_gateway_to_its_own_caller_leaves_the_key_test() -> Nil {
  unchanged(Renews, Ingress, generic_401)
}

pub fn a_no_of_the_hub_leaves_the_key_test() -> Nil {
  unchanged(Renews, HubRefused, "not sent: the hub refused it: unauthorized")
}

/// The next call goes out with the same key, and nobody asks the provider.
fn unchanged(refresh: Refresh, reply: Reply, start: String) -> Nil {
  use stand <- stand(refresh, reply, fn(_) { Nil })
  let before = row(stand.hub)
  assert string.starts_with(call(stand, "c1"), start)
  assert string.starts_with(call(stand, "c2"), start)
  assert row(stand.hub) == before
  assert all(stand.sent) == ["at-first", "at-first"]
  assert all(stand.refreshed) == []
}

/// A person with the key `at-first` of a 2025-11-25 server. A call with this key
/// gets `reply`, and `meanwhile` happens before it arrives.
fn stand(
  refresh: Refresh,
  reply: Reply,
  meanwhile: fn(Stand) -> Nil,
  run: fn(Stand) -> Nil,
) -> Nil {
  use hub <- tools_support.hub(Works)
  tools_support.text("ask")
  |> tools_support.personal
  |> string.replace("2026-07-28", "2025-11-25")
  |> tools_support.publish(hub, _)
  let sent = process.new_subject()
  let refreshed = process.new_subject()
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys =
    mcp_hub.keys(hub.database, vault, fn(_, form) {
      case list.key_find(form, "code") {
        Ok(account) -> Ok(grant(account, refresh))
        Error(Nil) -> {
          process.send(refreshed, Nil)
          case refresh {
            Renews | WithoutRefresh -> Ok(grant("second", refresh))
            Revoked -> Error(mcp_hub.grant_over)
            Holds(asked) -> {
              let release = process.new_subject()
              process.send(asked, release)
              let assert Ok(Nil) = process.receive(release, 10_000)
              Ok(grant("second", refresh))
            }
          }
        }
      }
    })
  let browser = api_session_support.sign_in(hub.context)
  let assert Some(mcp) = hub.context.mcp
  let hub = with_tools(hub, McpTools(..mcp, keys:))
  personal_keys_test.connect(hub, browser, "first")
  let #(_, turn) = send_support.claimed(hub.context)
  let stand = Stand(hub:, browser:, turn:, sent:, refreshed:)
  let refusal = serve(reply)
  let gateway = fn(headers, body) {
    let assert Ok(header) = list.key_find(headers, "x-kumonren-key")
    let assert Ok(#(_, key)) = string.split_once(header, " Bearer ")
    process.send(sent, key)
    case key == "at-first" {
      True -> {
        meanwhile(stand)
        refusal(headers, body)
      }
      False -> mcp.gateway(headers, body)
    }
  }
  let hub = with_tools(hub, McpTools(..mcp, keys:, gateway:))
  run(Stand(..stand, hub:))
}

/// A real HTTP server in the place of the gateway, so that the headers of its
/// answers are read as they arrive.
fn serve(reply: Reply) -> mcp_calls.Gateway {
  let admitted = [#("x-kumonren-mcp-admitted", "yes")]
  let #(status, headers, body) = case reply {
    Provider(status) -> #(status, admitted, "")
    Ingress -> #(401, [], "authentication failure")
    HubRefused -> #(
      401,
      admitted,
      "{\"id\":1,\"result\":{\"isError\":true,\"content\":[{\"type\":\"text\",\"text\":\"kumonren refused: unauthorized\"}]}}",
    )
  }
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(_) {
      list.fold(headers, response.new(status), fn(response, header) {
        response.set_header(response, header.0, header.1)
      })
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, 5000)
  mcp_calls.gateway(
    "http://127.0.0.1:" <> int.to_string(number) <> "/mcp",
    5000,
  )
}

fn with_tools(hub: Hub, tools: context.McpTools) -> Hub {
  let context: Context = Context(..hub.context, mcp: Some(tools))
  Hub(..hub, context:)
}

fn grant(account: String, refresh: Refresh) -> String {
  let token = case refresh {
    WithoutRefresh -> ""
    Renews | Revoked | Holds(_) -> ",\"refresh_token\":\"rt-1\""
  }
  "{\"access_token\":\"at-"
  <> account
  <> "\",\"token_type\":\"Bearer\",\"expires_in\":86400"
  <> token
  <> "}"
}

fn keys_and_tool(hub: Hub) -> #(mcp_hub.Keys, mcp_hub.Tool) {
  let assert Some(mcp) = hub.context.mcp
  let assert Ok(tool) =
    mcp_hub.describe_tool(
      mcp.catalog,
      scopes: ["company"],
      reference: hub.server <> "/find",
    )
  #(mcp.keys, tool)
}

fn call(stand: Stand, id: String) -> String {
  tools_support.call(stand.hub, stand.turn, id, "find", "{}")
  |> send_support.content
}

type Row {
  Row(sealed: String, expires: String, asked: String)
}

fn row(hub: Hub) -> Row {
  let decoder = {
    use sealed <- decode.field(0, decode.string)
    use expires <- decode.field(1, decode.string)
    use asked <- decode.field(2, decode.string)
    decode.success(Row(sealed:, expires:, asked:))
  }
  let assert Ok(returned) =
    pog.query(
      "select encode(sealed, 'hex'), coalesce(expires_at::text, ''), coalesce(asked_at::text, '') from mcp_hub.person_key where server = $1 and person = 'local'",
    )
    |> pog.parameter(pog.text(hub.server))
    |> pog.returning(decoder)
    |> pog.execute(hub.database)
  let assert [row] = returned.rows
  row
}

fn make_old(hub: Hub) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update mcp_hub.person_key set expires_at = clock_timestamp() where server = $1 and person = 'local'",
    )
    |> pog.parameter(pog.text(hub.server))
    |> pog.execute(hub.database)
  Nil
}

fn all(log: Subject(a)) -> List(a) {
  case process.receive(log, 0) {
    Ok(one) -> [one, ..all(log)]
    Error(Nil) -> []
  }
}
