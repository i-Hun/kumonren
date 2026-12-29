//// The servers that the gateway gets.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Personal, Shared, SignIn}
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
  assert crm == Server("crm", "https://crm.example/mcp", Shared, None)
  let header = Some("authorization")
  assert mail == Server("mail", "http://mail:8080/mcp", Shared, header)
  let none = ports.Keys(..keys, find: fn(_, _) { Ok(None) })
  let assert Ok(servers) = routes(none)
  assert list.all(servers, fn(server) { server.key_header == None })
  // A file without the key would stop the calls of this server.
  let away =
    ports.Keys(..keys, find: fn(_, _) { Error(ports.StoreUnavailable) })
  assert routes(away) == Error(mcp_hub.CatalogUnavailable)
}

/// It looks for no key: the header is the same for everybody, and a person who
/// connects later needs no new file.
pub fn a_server_with_personal_keys_takes_them_in_one_header_test() -> Nil {
  let mail = catalog_support.personal(catalog_support.mail)
  let away =
    ports.Keys(..catalog_support.keys("http://other"), find: fn(_, _) {
      Error(ports.StoreUnavailable)
    })
  let sign_in =
    SignIn(
      authorization_endpoint: "https://login.example/authorize",
      token_endpoint: "https://login.example/token",
      client_id: "kumonren",
      scope: "mcp",
      at_sign_in: True,
    )
  let header = Some("authorization")
  assert catalog_support.store_of([#("mail", mail)])
    |> mcp_hub.gateway_routes(away, report: fn(_) { Nil })
    == Ok([Server("mail", "http://mail:8080/mcp", Personal(sign_in), header)])
}
