//// What runs in the hub for the gateway to MCP servers: the answers to its
//// questions and its configuration file. Without the answers the gateway sends
//// nothing.

import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import hub/context.{type Context}
import hub/mcp/approval
import hub/mcp/caller
import hub/mcp/gateway_file
import hub/mcp/settings.{type Settings} as mcp_settings
import mcp_hub
import wisp

/// Why the hub cannot answer the gateway.
pub type GatewayError {
  /// The secret of the keys of the servers.
  SecretTooShort
}

/// For the log of a start that failed.
pub fn gateway_error_to_string(error: GatewayError) -> String {
  case error {
    SecretTooShort -> "the secret of the MCP keys is too short"
  }
}

/// The channel of decisions and the writer of the configuration file.
pub fn supervised(
  context: Context,
  settings: Settings,
  bind: String,
) -> Result(List(ChildSpecification(Nil)), GatewayError) {
  let catalog = mcp_hub.catalog(context.db)
  use keys <- result.map(
    mcp_hub.keys(context.db, settings.secret)
    |> result.replace_error(SecretTooShort),
  )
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
      scopes: caller.scopes(context, _),
      approve: fn(token, reference, params, asks) {
        approval.approve(context, token, reference, params, asks)
      },
      report: fn(detail) { wisp.log_error("mcp call: " <> detail) },
    )
  [decisions, gateway_file.supervised(settings, context.turn_key, catalog)]
}
