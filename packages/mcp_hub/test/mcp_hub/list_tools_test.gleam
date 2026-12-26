//// The tools that a person who writes an agent can name.

import gleam/list
import mcp_hub
import mcp_hub/catalog_support

fn listed(scopes: List(String)) -> List(String) {
  let assert Ok(tools) =
    mcp_hub.list_tools(catalog_support.store(), scopes:, report: fn(_) { Nil })
  list.map(tools, fn(tool) { tool.reference })
}

pub fn every_tool_of_the_scopes_comes_by_name_test() -> Nil {
  assert listed(catalog_support.everything)
    == ["crm/delete_customer", "crm/find_customer", "mail/send"]
}

pub fn a_server_outside_the_scopes_is_not_listed_test() -> Nil {
  assert listed([]) == []
  assert listed(["team/nobody"]) == []
}
