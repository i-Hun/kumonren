//// The servers that the gateway gets.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/gateway_config.{Server}
import mcp_hub/ports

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

pub fn the_gateway_learns_where_an_older_server_wants_its_key_test() -> Nil {
  let keys = catalog_support.keys("http://mail:8080/mcp")
  let routes = fn(keys) {
    mcp_hub.gateway_routes(catalog_support.store(), keys, report: fn(_) { Nil })
  }
  let assert Ok([crm, mail]) = routes(keys)
  // This one gets its key with the yes of the hub.
  assert crm == Server("crm", "https://crm.example/mcp", key_header: None)
  assert mail
    == Server("mail", "http://mail:8080/mcp", key_header: Some("authorization"))
  let assert Ok(servers) = routes(ports.Keys(..keys, find: fn(_) { Ok(None) }))
  assert list.all(servers, fn(server) { server.key_header == None })
  // A file without the key would stop the calls of this server.
  let away = ports.Keys(..keys, find: fn(_) { Error(ports.StoreUnavailable) })
  assert routes(away) == Error(mcp_hub.CatalogUnavailable)
}
