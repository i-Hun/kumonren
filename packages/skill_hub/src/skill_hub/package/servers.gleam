//// The MCP servers that a package names, in `.mcp.json` or in the manifest of
//// a plugin. A remote one is listed for a person to connect; a local one would
//// run code of the package, so it is left out. Headers and variables are not
//// read: they may hold keys. What cannot be read is reported, never dropped.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set
import gleam/string
import gleam/uri
import skill_hub/domain
import skill_hub/outside.{
  type Entry, type LeftOut, type Server, LeftOut, Link, Regular, Server,
}

const limit = 50

/// In bytes, of one manifest. A larger one is not parsed.
const manifest_limit = 100_000

const name_limit = 100

const url_limit = 2000

/// What one manifest names: the servers by name, and whether it has hooks.
type Manifest {
  Manifest(servers: List(#(String, Dynamic)), hooks: Bool, more: List(String))
}

type Found {
  Listed(Server)
  Left(LeftOut)
}

pub fn read(entries: List(Entry)) -> #(List(Server), List(LeftOut)) {
  let found = list.flat_map(entries, manifest(_, entries))
  let #(servers, left_out, _) =
    list.fold(found, #([], [], set.new()), fn(taken, found) {
      let #(servers, left_out, seen) = taken
      case found {
        Left(left) -> #(servers, [left, ..left_out], seen)
        Listed(server) ->
          case set.contains(seen, server), set.size(seen) < limit {
            True, _ -> taken
            False, True -> #(
              [server, ..servers],
              left_out,
              set.insert(seen, server),
            )
            False, False -> #(
              servers,
              [LeftOut(server.name, "too_many_servers"), ..left_out],
              seen,
            )
          }
      }
    })
  #(list.reverse(servers), list.reverse(left_out) |> list.take(limit * 4))
}

fn manifest(entry: Entry, entries: List(Entry)) -> List(Found) {
  case list.reverse(string.split(entry.path, "/")) {
    [".mcp.json", ..] -> file(entry, entry.path, flat: True)
    ["plugin.json", ".claude-plugin", ..above] -> {
      let root = case above {
        [] -> ""
        _ -> string.join(list.reverse(above), "/") <> "/"
      }
      plugin(entry, root, entries)
    }
    _ -> []
  }
}

/// The manifest of a plugin names its servers in place, or in another file.
fn plugin(entry: Entry, root: String, entries: List(Entry)) -> List(Found) {
  case parsed(entry, entry.path, flat: False) {
    Error(left) -> [Left(left)]
    Ok(Manifest(servers:, hooks:, more:)) -> {
      let hooks = case hooks {
        True -> [Left(LeftOut(entry.path <> ": hooks", "hook"))]
        False -> []
      }
      let more =
        list.flat_map(list.take(more, 10), fn(path) {
          let path = case path {
            "./" <> rest -> root <> rest
            _ -> root <> path
          }
          // `.mcp.json` is read by its name.
          use <- bool.guard(
            when: string.ends_with(path, ".mcp.json"),
            return: [],
          )
          case list.find(entries, fn(entry) { entry.path == path }) {
            Ok(other) -> file(other, path, flat: True)
            Error(Nil) -> [Left(LeftOut(path, "unreadable_manifest"))]
          }
        })
      list.flatten([list.map(servers, server(entry.path, _)), hooks, more])
    }
  }
}

fn file(entry: Entry, path: String, flat flat: Bool) -> List(Found) {
  case parsed(entry, path, flat:) {
    Error(left) -> [Left(left)]
    Ok(Manifest(servers:, ..)) -> list.map(servers, server(path, _))
  }
}

/// `flat` also takes a file that is the map of servers itself.
fn parsed(
  entry: Entry,
  path: String,
  flat flat: Bool,
) -> Result(Manifest, LeftOut) {
  let unreadable = LeftOut(path, "unreadable_manifest")
  case entry.content {
    Link -> Error(LeftOut(path, "link"))
    Regular(bytes) -> {
      use <- bool.guard(
        when: bit_array.byte_size(bytes) > manifest_limit,
        return: Error(LeftOut(path, "too_large")),
      )
      let object = decode.dict(decode.string, decode.dynamic)
      use fields <- result.try(
        bit_array.to_string(bytes)
        |> result.try(fn(text) {
          json.parse(text, object) |> result.replace_error(Nil)
        })
        |> result.replace_error(unreadable),
      )
      let hooks = dict.has_key(fields, "hooks")
      case dict.get(fields, "mcpServers") {
        Error(Nil) if flat ->
          Ok(Manifest(dict.to_list(fields), hooks: False, more: []))
        Error(Nil) -> Ok(Manifest([], hooks:, more: []))
        Ok(value) -> {
          let named =
            decode.one_of(object |> decode.map(fn(map) { #(map, []) }), [
              decode.string |> decode.map(fn(one) { #(dict.new(), [one]) }),
              decode.list(decode.string)
                |> decode.map(fn(many) { #(dict.new(), many) }),
            ])
          use #(map, more) <- result.map(
            decode.run(value, named) |> result.replace_error(unreadable),
          )
          Manifest(dict.to_list(map), hooks:, more:)
        }
      }
    }
  }
}

fn server(file: String, named: #(String, Dynamic)) -> Found {
  let #(name, value) = named
  // The name goes into reports and the database, so it is looked at first.
  let shown = name != "" && string.length(name) <= name_limit && is_seen(name)
  use <- bool.guard(
    when: !shown,
    return: Left(LeftOut(file, "unreadable_server")),
  )
  let left = fn(reason) { Left(LeftOut(file <> ": " <> name, reason)) }
  let field = fn(key) { decode.run(value, decode.at([key], decode.dynamic)) }
  let text = fn(key, or) {
    case field(key) {
      Error(_) -> Ok(or)
      Ok(found) -> decode.run(found, decode.string) |> result.replace_error(Nil)
    }
  }
  case field("command"), text("url", ""), text("type", "http") {
    Ok(_), _, _ -> left("local_server")
    Error(_), Ok(url), Ok(transport) ->
      case
        address(url),
        list.contains(["http", "sse", "streamable-http"], transport)
      {
        Ok(url), True -> Listed(Server(name:, url:, transport:))
        _, _ -> left("unreadable_server")
      }
    Error(_), _, _ -> left("unreadable_server")
  }
}

fn is_seen(text: String) -> Bool {
  domain.hidden_character(text) == None
  && !string.contains(text, "\n")
  && !string.contains(text, "\t")
}

/// Without user, password, query and fragment: they may hold keys.
fn address(url: String) -> Result(String, Nil) {
  use <- bool.guard(
    when: string.length(url) > url_limit || !is_seen(url),
    return: Error(Nil),
  )
  use parsed <- result.try(uri.parse(url))
  case parsed.scheme, parsed.host {
    Some("https"), Some(host) | Some("http"), Some(host) if host != "" ->
      Ok(uri.to_string(
        uri.Uri(..parsed, userinfo: None, query: None, fragment: None),
      ))
    _, _ -> Error(Nil)
  }
}
