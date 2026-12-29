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
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import gleam/uri
import skill_hub/domain
import skill_hub/outside.{
  type Entry, type LeftOut, type Server, LeftOut, Link, Regular, Server,
}

const limit = 50

/// In bytes, of all manifests together: parsing is the costly part.
const manifest_limit = 200_000

const manifest_count = 50

/// Lines about manifests in the report.
const report_limit = 200

const name_limit = 100

const url_limit = 2000

const path_limit = 500

/// What one manifest names: the servers by name, whether it has hooks, and the
/// other files with servers.
type Manifest {
  Manifest(servers: List(#(String, Dynamic)), hooks: Bool, more: List(String))
}

type Found {
  Listed(Server)
  Left(LeftOut)
}

/// A manifest or an address that says nothing that can be used.
type Unreadable {
  Unreadable
}

/// A file to read once: its path, the root of its plugin and whether it is the
/// manifest of a plugin.
type Wanted {
  Wanted(path: String, root: String, plugin: Bool)
}

/// What is read so far. Every list is newest first. `about` is what is said
/// about whole manifests and their hooks.
type Taken {
  Taken(
    found: List(Found),
    about: List(LeftOut),
    seen: set.Set(String),
    bytes: Int,
    count: Int,
  )
}

pub fn read(entries: List(Entry)) -> #(List(Server), List(LeftOut)) {
  let files =
    list.map(entries, fn(entry) { #(entry.path, entry) }) |> dict.from_list
  let named =
    list.filter_map(entries, fn(entry) {
      wanted(entry) |> option.to_result(Nil)
    })
  let taken =
    walk(files, named, [], Taken([], [], set.new(), manifest_limit, 0))
  let #(servers, left_out) = kept(list.reverse(taken.found))
  // Hooks and whole files first, so that a cut takes servers before them.
  let report = list.append(list.reverse(taken.about), left_out)
  case list.drop(report, report_limit) {
    [] -> #(servers, report)
    _ -> #(
      servers,
      list.append(list.take(report, report_limit), [LeftOut("", "report_cut")]),
    )
  }
}

/// Each server once, up to the limit.
fn kept(found: List(Found)) -> #(List(Server), List(LeftOut)) {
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
  #(list.reverse(servers), list.reverse(left_out))
}

fn wanted(entry: Entry) -> Option(Wanted) {
  case list.reverse(string.split(entry.path, "/")) {
    [".mcp.json", ..] -> Some(Wanted(entry.path, "", False))
    ["plugin.json", ".claude-plugin", ..above] -> {
      let root = case above {
        [] -> ""
        _ -> string.join(list.reverse(above), "/") <> "/"
      }
      Some(Wanted(entry.path, root, True))
    }
    _ -> None
  }
}

/// The named manifests first, then the files that plugins name, which `next`
/// collects.
fn walk(
  files: dict.Dict(String, Entry),
  now: List(Wanted),
  next: List(Wanted),
  taken: Taken,
) -> Taken {
  case now, next {
    [], [] -> taken
    [], _ -> walk(files, list.reverse(next), [], taken)
    [first, ..rest], _ -> {
      use <- bool.lazy_guard(
        when: set.contains(taken.seen, first.path),
        return: fn() { walk(files, rest, next, taken) },
      )
      let taken = Taken(..taken, seen: set.insert(taken.seen, first.path))
      let #(taken, more) = one(files, first, taken)
      walk(files, rest, list.append(more, next), taken)
    }
  }
}

/// Reads one manifest, within what is left for all of them.
fn one(
  files: dict.Dict(String, Entry),
  wanted: Wanted,
  taken: Taken,
) -> #(Taken, List(Wanted)) {
  let left = fn(taken: Taken, reason) {
    let line = LeftOut(wanted.path, reason)
    #(Taken(..taken, about: [line, ..taken.about]), [])
  }
  case dict.get(files, wanted.path) |> result.map(fn(entry) { entry.content }) {
    Error(Nil) -> left(taken, "unreadable_manifest")
    Ok(Link) -> left(taken, "link")
    Ok(Regular(bytes)) -> {
      let size = bit_array.byte_size(bytes)
      use <- bool.lazy_guard(
        when: size > taken.bytes || taken.count >= manifest_count,
        return: fn() { left(taken, "too_large") },
      )
      let taken =
        Taken(..taken, bytes: taken.bytes - size, count: taken.count + 1)
      case parsed(bytes, flat: !wanted.plugin) {
        Error(Unreadable) -> left(taken, "unreadable_manifest")
        Ok(manifest) -> add(wanted, manifest, taken)
      }
    }
  }
}

fn add(
  wanted: Wanted,
  manifest: Manifest,
  taken: Taken,
) -> #(Taken, List(Wanted)) {
  let about = case manifest.hooks && wanted.plugin {
    True -> [LeftOut(wanted.path <> ": hooks", "hook"), ..taken.about]
    False -> taken.about
  }
  let found =
    list.fold(manifest.servers, taken.found, fn(found, named) {
      [server(wanted.path, named), ..found]
    })
  // A path goes into the report and the database, so it is looked at first.
  let #(named, unseen) =
    list.partition(manifest.more, fn(other) {
      // Bytes: one grapheme can be of any size.
      bit_array.byte_size(bit_array.from_string(other)) <= path_limit
      && is_seen(other)
    })
  let about = case unseen {
    [] -> about
    _ -> [LeftOut(wanted.path, "unreadable_manifest"), ..about]
  }
  let more =
    list.map(named, fn(other) {
      let other = case other {
        "./" <> rest -> rest
        _ -> other
      }
      Wanted(wanted.root <> other, wanted.root, False)
    })
  #(Taken(..taken, found:, about:), more)
}

/// `flat` also takes a file that is the map of servers itself.
fn parsed(bytes: BitArray, flat flat: Bool) -> Result(Manifest, Unreadable) {
  let object = decode.dict(decode.string, decode.dynamic)
  use fields <- result.try(
    bit_array.to_string(bytes)
    |> result.try(fn(text) {
      json.parse(text, object) |> result.replace_error(Nil)
    })
    |> result.replace_error(Unreadable),
  )
  let hooks = dict.has_key(fields, "hooks")
  case dict.get(fields, "mcpServers") {
    Error(Nil) if flat -> Ok(Manifest(dict.to_list(fields), hooks:, more: []))
    Error(Nil) -> Ok(Manifest([], hooks:, more: []))
    Ok(value) -> {
      let named =
        decode.one_of(object |> decode.map(fn(map) { #(map, []) }), [
          decode.string |> decode.map(fn(one) { #(dict.new(), [one]) }),
          decode.list(decode.string)
            |> decode.map(fn(many) { #(dict.new(), many) }),
        ])
      use #(map, more) <- result.map(
        decode.run(value, named) |> result.replace_error(Unreadable),
      )
      Manifest(dict.to_list(map), hooks:, more:)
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
  && !string.contains(text, "\r")
  && !string.contains(text, "\t")
}

/// Without user, password, query and fragment: they may hold keys.
fn address(url: String) -> Result(String, Unreadable) {
  use <- bool.guard(
    when: string.length(url) > url_limit || !is_seen(url),
    return: Error(Unreadable),
  )
  use parsed <- result.try(uri.parse(url) |> result.replace_error(Unreadable))
  case parsed.scheme, parsed.host {
    Some("https"), Some(host) | Some("http"), Some(host) if host != "" ->
      Ok(uri.to_string(
        uri.Uri(..parsed, userinfo: None, query: None, fragment: None),
      ))
    _, _ -> Error(Unreadable)
  }
}
