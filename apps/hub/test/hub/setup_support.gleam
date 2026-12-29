//// Deterministic dependencies for requests through the personal setup routes.

import gleam/dict
import gleam/option.{type Option}
import gleam/string
import hub/context.{type Context, Context}
import hub/setup/flow.{type Setup}
import hub/setup/service
import hub/support

pub fn settings() -> fn(String) -> Option(String) {
  [
    #("KUMONREN_MODEL_SETUP", "ui"),
    #("KUMONREN_MCP_SECRET", string.repeat("m", 32)),
    #("KUMONREN_MCP_CERTIFICATES", "/unused"),
    #("KUMONREN_MCP_GATEWAY_CONFIG", "/unused/config.json"),
    #("KUMONREN_MCP_HOST", "hub"),
    #("KUMONREN_MCP_GATEWAY_URL", "http://127.0.0.1:1"),
    ..support.settings()
  ]
  |> dict.from_list
  |> support.reader
}

pub fn with_setup(context: Context, setup: Setup) -> Context {
  Context(
    ..context,
    installation: service.Dependencies(
      setting: setup.environment,
      setup: fn(_, _) { setup },
    ),
  )
}
