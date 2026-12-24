//// One tool of the catalog, for those who may use it.

import gleam/json
import mcp_calls
import mcp_hub
import mcp_hub/catalog_support.{everything, store}
import mcp_hub/describe_tool/handler

pub fn a_tool_outside_of_the_scopes_does_not_exist_test() {
  let describe = fn(scopes, reference) {
    mcp_hub.describe_tool(store(), scopes:, reference:)
  }
  let absent = Error(mcp_hub.NoSuchTool)
  assert describe(["installation"], "crm/find_customer") == absent
  assert describe(everything, "crm/other") == absent
  assert describe(everything, "nobody/find_customer") == absent
  assert describe(everything, "empty/find_customer") == absent
  assert describe(everything, "find_customer") == absent
  assert describe(everything, "crm/delete_customer/x") == absent
}

pub fn a_description_has_the_whole_schema_test() {
  let assert Ok(tool) =
    mcp_hub.describe_tool(store(), everything, "crm/find_customer")
  let assert Ok(output) =
    json.parse(
      "{\"type\":\"object\",\"properties\":{}}",
      mcp_calls.output_schema_decoder(),
    )
  assert tool
    == handler.Description(
      server: "crm",
      name: "find_customer",
      description: "Finds a customer by name",
      input_schema: "{\"type\":\"object\",\"x\":[1,1.5,true,null]}",
      output:,
      asks: False,
      protocol: "2026-07-28",
    )
  let assert Ok(send) = mcp_hub.describe_tool(store(), everything, "mail/send")
  assert send.asks
  assert send.protocol == "2025-11-25"
}
