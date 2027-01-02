//// A server refuses the key of a person with HTTP 401: the next call gets a new
//// one, and the refused call is not made again.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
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
  use stand <- stand(Renews, 401, fn(_) { Nil })
  assert_refused(call(stand, "c1"), 401)
  assert all(stand.sent) == ["at-first"]
  assert all(stand.refreshed) == []
  assert call(stand, "c2") == "worked"
  assert all(stand.sent) == ["at-second"]
  assert all(stand.refreshed) == [Nil]
}

pub fn a_revoked_grant_asks_the_person_to_connect_again_test() -> Nil {
  use stand <- stand(Revoked, 401, fn(_) { Nil })
  assert_refused(call(stand, "c1"), 401)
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
  use stand <- stand(Renews, 401, reconnect)
  assert_refused(call(stand, "c1"), 401)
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
  use stand <- stand(Holds(asked), 401, renewal)
  assert_refused(call(stand, "c1"), 401)
  let assert Ok(#(release, before)) = process.receive(claimed, 0)
  assert before.asked != ""
  assert row(stand.hub) == before
  process.send(release, Nil)
  let assert Ok(Ok(_)) = process.receive(done, 5000)
  assert call(stand, "c2") == "worked"
  assert all(stand.sent) == ["at-first", "at-second"]
  assert all(stand.refreshed) == [Nil]
}

pub fn a_refused_key_without_a_refresh_token_stays_test() -> Nil {
  unchanged(WithoutRefresh, 401)
}

pub fn a_forbidden_call_leaves_the_key_test() -> Nil {
  unchanged(Renews, 403)
}

fn unchanged(refresh: Refresh, status: Int) -> Nil {
  use stand <- stand(refresh, status, fn(_) { Nil })
  let before = row(stand.hub)
  assert_refused(call(stand, "c1"), status)
  assert row(stand.hub) == before
  assert all(stand.refreshed) == []
}

/// A person with the key `at-first` of a 2025-11-25 server, which refuses this
/// key with `status`. `meanwhile` happens before the refusal arrives.
fn stand(
  refresh: Refresh,
  status: Int,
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
  let gateway = fn(headers, body) {
    let assert Ok(header) = list.key_find(headers, "x-kumonren-key")
    let assert Ok(#(_, key)) = string.split_once(header, " Bearer ")
    process.send(sent, key)
    case key == "at-first" {
      True -> {
        meanwhile(stand)
        Error(mcp_calls.TurnedAway(status))
      }
      False -> mcp.gateway(headers, body)
    }
  }
  let hub = with_tools(hub, McpTools(..mcp, keys:, gateway:))
  run(Stand(..stand, hub:))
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

fn assert_refused(content: String, status: Int) -> Nil {
  assert string.starts_with(
    content,
    "not done: the answer was HTTP " <> int.to_string(status) <> " ",
  )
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
