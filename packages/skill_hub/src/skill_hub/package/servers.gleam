//// The MCP servers that a package names, in `.mcp.json` or in the manifest of
//// a plugin. A remote one is listed for a person to connect; a local one would
//// run code of the package, so it is left out. Headers and variables are not
//// read: they may hold keys.

import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import skill_hub/outside.{
  type Entry, type LeftOut, type Server, LeftOut, Regular, Server,
}

type Named {
  Named(url: Option(String), transport: Option(String), local: Bool)
}

const limit = 50

pub fn read(entries: List(Entry)) -> #(List(Server), List(LeftOut)) {
  let #(servers, left_out) =
    list.flat_map(entries, named)
    |> list.fold(#([], []), fn(taken, found) {
      let #(servers, left_out) = taken
      let #(file, name, server) = found
      let left = fn(reason) {
        #(servers, [LeftOut(file <> ": " <> name, reason), ..left_out])
      }
      case server {
        Named(local: True, ..) -> left("local_server")
        Named(url: None, ..) -> left("unreadable_server")
        Named(url: Some(url), transport:, ..) ->
          case address(url) {
            Error(Nil) -> left("unreadable_server")
            Ok(url) -> {
              let transport = option.unwrap(transport, "http")
              let server = Server(name:, url:, transport:)
              case list.contains(servers, server) {
                True -> taken
                False -> #([server, ..servers], left_out)
              }
            }
          }
      }
    })
  #(list.reverse(servers) |> list.take(limit), list.reverse(left_out))
}

fn named(entry: Entry) -> List(#(String, String, Named)) {
  let manifest = case list.reverse(string.split(entry.path, "/")) {
    [".mcp.json", ..] | ["plugin.json", ".claude-plugin", ..] -> True
    _ -> False
  }
  case manifest, entry.content {
    True, Regular(bytes) -> {
      let server = {
        use url <- decode.optional_field(
          "url",
          None,
          decode.optional(decode.string),
        )
        use transport <- decode.optional_field(
          "type",
          None,
          decode.optional(decode.string),
        )
        use command <- decode.optional_field(
          "command",
          None,
          decode.optional(decode.string),
        )
        decode.success(Named(url:, transport:, local: command != None))
      }
      let servers = {
        use found <- decode.field(
          "mcpServers",
          decode.dict(decode.string, server),
        )
        decode.success(found)
      }
      bit_array.to_string(bytes)
      |> result.try(fn(text) {
        json.parse(text, servers) |> result.replace_error(Nil)
      })
      |> result.map(dict.to_list)
      |> result.unwrap([])
      |> list.map(fn(found) { #(entry.path, found.0, found.1) })
    }
    True, outside.Link | False, outside.Link | False, Regular(_) -> []
  }
}

/// Without user, password, query and fragment: they may hold keys.
fn address(url: String) -> Result(String, Nil) {
  use parsed <- result.try(uri.parse(url))
  case parsed.scheme, parsed.host {
    Some("https"), Some(host) | Some("http"), Some(host) if host != "" ->
      Ok(uri.to_string(
        uri.Uri(..parsed, userinfo: None, query: None, fragment: None),
      ))
    _, _ -> Error(Nil)
  }
}
