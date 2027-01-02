//// What the model hears when it searches for MCP tools through send.

import exception
import gleam/json
import gleam/option.{Some}
import gleam/string
import hub/context.{Context, McpTools}
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/send_support
import hub/support.{type Turn}
import mcp_hub

const customer = "find a customer"

const nonsense = "qzxvjkqz"

fn find(hub: Hub, turn: Turn, text: String) -> #(Int, String) {
  tools_support.ask(hub, turn, support.fresh("find"), "find_tools", [
    #("text", json.to_string(json.string(text))),
  ])
}

fn with_catalog(hub: Hub, catalog: mcp_hub.Catalog) -> Hub {
  let assert Some(tools) = hub.context.mcp
  let mcp = Some(McpTools(..tools, catalog:))
  Hub(..hub, context: Context(..hub.context, mcp:))
}

fn switch_off(catalog: mcp_hub.Catalog, scope: String, name: String) -> Nil {
  assert mcp_hub.switch_server(
      catalog,
      scope:,
      name:,
      to: mcp_hub.off,
      person: "local",
    )
    == Ok(Nil)
}

pub fn an_empty_visible_catalog_does_not_reveal_a_team_server_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let catalog = mcp_hub.catalog(hub.database)
  let hidden = support.fresh("private-crm")
  let team = "team/" <> support.fresh("outside")
  let assert Ok(_) =
    mcp_hub.publish_server(
      catalog,
      scope: team,
      name: hidden,
      body: tools_support.text("ask"),
      person: "local",
    )
  use <- exception.defer(fn() { switch_off(catalog, team, hidden) })
  switch_off(catalog, "company", hub.server)
  let assert Ok(_) =
    mcp_hub.describe_tool(catalog, scopes: [team], reference: hidden <> "/find")

  // Isolate the fixture's tools without removing the team server from the catalog.
  let catalog = mcp_hub.only(catalog, [hub.server <> "/*", hidden <> "/*"])
  let hub = with_catalog(hub, catalog)
  let #(_, turn) = send_support.claimed(hub.context)
  let advice =
    "no MCP tools are available to you. An administrator can connect a server on the Tool servers page."
  let matching = send_support.content(find(hub, turn, customer))
  let unrelated = send_support.content(find(hub, turn, nonsense))
  assert matching == advice
  assert unrelated == advice
}

pub fn a_populated_catalog_with_no_match_suggests_other_words_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let catalog =
    mcp_hub.only(mcp_hub.catalog(hub.database), [hub.server <> "/*"])
  let hub = with_catalog(hub, catalog)
  let #(_, turn) = send_support.claimed(hub.context)
  assert string.contains(
    send_support.content(find(hub, turn, customer)),
    hub.server <> "/find",
  )
  assert send_support.content(find(hub, turn, nonsense))
    == "no tool fits. Try other words, in English too"
}

pub fn an_unavailable_catalog_lookup_asks_the_caller_to_retry_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, turn) = send_support.claimed(hub.context)
  use nowhere <- support.nowhere
  // Only lookup uses the disconnected store; the turn, rights and keys are live.
  let unavailable = with_catalog(hub, mcp_hub.catalog(nowhere))
  assert find(unavailable, turn, customer)
    == #(503, "{\"error\":\"try_again\"}")
  assert find(hub, turn, customer).0 == 200
}
