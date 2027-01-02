//// The routes of the public API for tool servers and the accounts at them.

import gleam/http.{type Method, Delete, Get, Post, Put}
import hub/connections_api
import hub/context.{type Context}
import hub/mcp_server_draft
import hub/mcp_servers_api
import hub/own_servers_api
import people.{type Person}
import wisp.{type Request, type Response}

type Serve =
  fn(Request, Context, Person, List(String)) -> Response

pub fn all() -> List(#(Method, List(String), Serve)) {
  let key = ["mcp-servers", "{name}", "key"]
  let signed_in = ["mcp-server-drafts", "signed-in"]
  [
    #(Get, ["mcp-servers"], mcp_servers_api.index),
    #(Post, ["mcp-server-drafts"], mcp_server_draft.draft),
    #(Post, signed_in, mcp_server_draft.signed_in),
    #(Put, ["mcp-servers", "{name}"], mcp_servers_api.put),
    #(Put, ["mcp-servers", "{name}", "on"], mcp_servers_api.switch),
    #(Put, key, mcp_servers_api.put_key),
    #(Delete, key, mcp_servers_api.forget_key),
    #(Get, ["own-tool-servers"], own_servers_api.index),
    #(Put, ["own-tool-servers", "{name}"], own_servers_api.put),
    #(Put, ["own-tool-servers", "{name}", "on"], own_servers_api.switch),
    #(Get, ["connections"], connections_api.index),
    #(Post, ["connections", "{server}"], connections_api.begin),
    #(Delete, ["connections", "{server}"], connections_api.forget),
  ]
}
