//// What the slices of the catalog share: from a name to a server and its tool.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Entry, type Server, type SignIn, type Tool}
import mcp_hub/ports
import mcp_hub/server_text

/// `unreadable` names the server and what is wrong with its text.
pub type Text {
  Readable(Server)
  Unreadable(problem: String)
}

/// The same catalog with only the tools that `names` hold, as `server/tool`, or
/// as `server/*` for all of a server.
pub fn only(store: ports.Catalog, names: List(String)) -> ports.Catalog {
  let named = fn(server, tool) {
    list.contains(names, catalog.reference(server, tool))
  }
  ports.Catalog(..store, offers: fn(server, tool) {
    store.offers(server, tool) && { named(server, tool) || named(server, "*") }
  })
}

/// The same catalog where nobody is asked about the tools for which `asks` says
/// no. It never asks about a tool that its text allows.
pub fn asking(
  store: ports.Catalog,
  asks: fn(catalog.Mode) -> Bool,
) -> ports.Catalog {
  ports.Catalog(..store, asks:)
}

/// The text of a server that is in use, or nothing when none was published.
pub fn server(
  store: ports.Catalog,
  entry: Entry,
) -> Result(Option(Text), ports.StoreError) {
  use body <- result.map(store.body(entry))
  use body <- option.map(body)
  case server_text.read(body) {
    Ok(server) -> {
      let offered = fn(tool: Tool) { store.offers(entry.name, tool.name) }
      let tools =
        list.filter(server.tools, offered) |> list.map(asked(store, _))
      Readable(catalog.Server(..server, tools:))
    }
    Error(problem) ->
      Unreadable(
        "server "
        <> entry.name
        <> ": "
        <> server_text.problem_to_string(problem),
      )
  }
}

fn asked(store: ports.Catalog, tool: Tool) -> Tool {
  let asks = case tool.mode {
    catalog.Allow -> False
    catalog.Ask | catalog.AskAlone -> store.asks(tool.mode)
  }
  case asks {
    True -> tool
    False -> catalog.Tool(..tool, mode: catalog.Allow)
  }
}

/// Every server with a text that can be read. The others are reported, and the
/// rest still works.
pub fn servers(
  store: ports.Catalog,
  which: fn(Entry) -> Bool,
  report: fn(String) -> Nil,
) -> Result(List(#(Entry, Server)), ports.StoreError) {
  use entries <- result.try(store.entries())
  list.filter(entries, which)
  |> list.try_map(fn(entry) {
    use text <- result.map(server(store, entry))
    case text {
      Some(Readable(server)) -> [#(entry, server)]
      Some(Unreadable(problem:)) -> {
        report(problem)
        []
      }
      None -> []
    }
  })
  |> result.map(list.flatten)
}

/// A server that wants the key of each person, and how they give it. One outside of
/// `scopes` does not exist.
pub fn with_sign_in(
  store: ports.Catalog,
  scopes: List(String),
  name: String,
) -> Result(Option(#(Entry, Server, SignIn)), ports.StoreError) {
  use entries <- result.try(store.entries())
  let entry =
    list.find(entries, fn(entry) {
      entry.name == name && list.contains(scopes, entry.scope)
    })
  case entry {
    Error(Nil) -> Ok(None)
    Ok(entry) -> {
      use text <- result.map(server(store, entry))
      case text {
        Some(Readable(server)) ->
          case server.key {
            catalog.Personal(sign_in) -> Some(#(entry, server, sign_in))
            catalog.Shared -> None
          }
        Some(Unreadable(_)) | None -> None
      }
    }
  }
}

/// Why there is no tool.
pub type Refusal {
  NoSuchTool
  Broken(detail: String)
  Store(ports.StoreError)
}

/// A tool that is not there and one outside of `scopes` look the same.
pub fn tool(
  store: ports.Catalog,
  scopes: List(String),
  server_name: String,
  tool_name: String,
) -> Result(#(Server, Tool), Refusal) {
  use entries <- result.try(store.entries() |> result.map_error(Store))
  use entry <- result.try(
    list.find(entries, fn(entry) {
      entry.name == server_name && list.contains(scopes, entry.scope)
    })
    |> result.replace_error(NoSuchTool),
  )
  use text <- result.try(server(store, entry) |> result.map_error(Store))
  use server <- result.try(case text {
    Some(Readable(server)) -> Ok(server)
    Some(Unreadable(problem:)) -> Error(Broken(problem))
    None -> Error(NoSuchTool)
  })
  list.find(server.tools, fn(tool) { tool.name == tool_name })
  |> result.map(fn(tool) { #(server, tool) })
  |> result.replace_error(NoSuchTool)
}
