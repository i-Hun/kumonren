//// A stateless source with each person's own OAuth connection.

import gleam/list
import gleam/option.{Some}
import gleam/uri
import hub/context.{type Context}
import hub/mcp/tools_support
import mcp_hub

pub fn server(url: String) -> String {
  tools_support.personal(
    "{\"url\":\""
    <> url
    <> "\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"Issues\",\"tools\":["
    <> "{\"name\":\"wiki_changes\",\"mode\":\"allow\",\"description\":\"Changes\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"}},"
    <> "{\"name\":\"wiki_access\",\"mode\":\"allow\",\"description\":\"Access\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"}}]}",
  )
}

pub fn connect(
  context: Context,
  server: String,
  person: String,
  scope: String,
) -> Nil {
  let assert Some(tools) = context.mcp
  let scopes = [scope, "company"]
  let callback = "https://hub.example/connections/callback/" <> server
  let assert Ok(Some(#(cookie, url))) =
    mcp_hub.begin_person_sign_in(
      tools.catalog,
      scopes,
      server,
      person,
      callback,
    )
  let assert Ok(address) = uri.parse(url)
  let assert Some(query) = address.query
  let assert Ok(query) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(query, "state")
  assert mcp_hub.finish_person_sign_in(
      tools.catalog,
      tools.keys,
      scopes,
      server,
      person,
      callback,
      mcp_hub.by_button,
      #(cookie, state, person),
    )
    == Ok("connected")
}
