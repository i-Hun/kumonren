//// The servers that the gateway gets.

import gleam/erlang/process
import gleam/string
import mcp_hub
import mcp_hub/catalog_support

pub fn one_bad_text_does_not_stop_the_others_test() -> Nil {
  let reported = process.new_subject()
  assert mcp_hub.routes(catalog_support.store(), report: process.send(
      reported,
      _,
    ))
    == Ok([
      #("crm", "https://crm.example/mcp"),
      #("mail", "http://mail:8080/mcp"),
    ])
  let assert Ok(problem) = process.receive(reported, 0)
  assert string.starts_with(problem, "server broken: ")
  let assert Error(mcp_hub.CatalogBroken(_)) =
    mcp_hub.describe_tool(
      catalog_support.store(),
      catalog_support.everything,
      "broken/x",
    )
  Nil
}
