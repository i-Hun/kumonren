//// What runs in the hub for the gateway to MCP servers: the answers to its
//// questions and its configuration file. Without the answers the gateway sends
//// nothing.

import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import hub/autonomy
import hub/context.{type Context}
import hub/mcp/approval
import hub/mcp/caller
import hub/mcp/gateway_file
import hub/mcp/settings.{type Settings} as mcp_settings
import mcp_hub
import wisp

/// The channel of decisions and the writer of the configuration file.
pub fn supervised(
  context: Context,
  settings: Settings,
  bind: String,
) -> List(ChildSpecification(Nil)) {
  let catalog = autonomy.catalog(context.database, context.autonomy)
  let keys =
    mcp_hub.keys(context.database, settings.vault, mcp_hub.ask_provider)
    |> mcp_hub.trusting(settings.authorities)
  let file = fn(name) { settings.certificates <> "/" <> name }
  let decisions =
    mcp_hub.decision_channel(
      catalog,
      keys,
      bind:,
      port: mcp_settings.decision_port,
      authority: file("ca.crt"),
      certificate: file("tls.crt"),
      key: file("tls.key"),
      caller: fn(token) {
        caller.of_token(context, token)
        |> result.map(fn(who) { #(who.person, who.scopes, who.tools) })
      },
      approve: fn(token, reference, params, mode, place) {
        approval.approve(context, keys, token, reference, params, mode, place)
      },
      report: fn(detail) { wisp.log_error("mcp call: " <> detail) },
    )
  let file = gateway_file.supervised(settings, context.turn_key, catalog, keys)
  [decisions, file]
}
