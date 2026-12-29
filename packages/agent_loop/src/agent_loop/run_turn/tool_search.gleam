//// Only a completed local search can extend the next request. Keep the
//// current reply's tools frozen, including when resuming between batches.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/tools.{type Tool}
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/set
import gleam/string

const limit = 5

pub type Catalog {
  Catalog(
    search: Option(String),
    offered: List(Tool),
    next: List(Tool),
    unloaded: Dict(String, Tool),
    searches: List(String),
    started: List(String),
  )
}

pub fn needs_search(all: List(Tool)) -> Bool {
  list.drop(all, 64) != []
}

pub fn new(all: List(Tool)) -> Catalog {
  case needs_search(all) {
    False -> Catalog(None, all, all, dict.new(), [], [])
    True -> {
      let index = dict.from_list(list.map(all, fn(tool) { #(tool.name, tool) }))
      // Providers flatten dotted names before checking uniqueness.
      let reserved =
        list.map(all, fn(tool) { string.replace(tool.name, ".", "_") })
      let name = unused(0, set.from_list(reserved))
      let names = string.join(list.map(all, fn(tool) { tool.name }), ",")
      let description =
        "Search by exact name or keywords. Matching tools become callable in the next reply. Available: "
        <> names
      let query = json.object([#("type", json.string("string"))])
      let schema =
        json.object([
          #("type", json.string("object")),
          #("properties", json.object([#("query", query)])),
          #("required", json.array(["query"], json.string)),
          #("additionalProperties", json.bool(False)),
        ])
      let initial = [tools.Tool(name, description, schema, tools.Shared)]
      Catalog(Some(name), initial, initial, index, [], [])
    }
  }
}

fn unused(n: Int, reserved: set.Set(String)) -> String {
  let name = case n {
    0 -> "search_tools"
    _ -> "search_tools_" <> int.to_string(n)
  }
  case set.contains(reserved, name) {
    True -> unused(n + 1, reserved)
    False -> name
  }
}

/// Apply durable entries only. Neither an assistant call nor text resembling a
/// result in the working copy proves that a search actually ran.
pub fn record(catalog: Catalog, entries: List(domain.Entry)) -> Catalog {
  case catalog.search {
    None -> catalog
    Some(name) ->
      list.fold(entries, catalog, fn(acc, entry) { apply(acc, entry, name) })
  }
}

fn apply(catalog: Catalog, entry: domain.Entry, name: String) -> Catalog {
  case entry {
    domain.Said(ports.Assistant(_, _, calls)) -> {
      let searches =
        list.filter_map(calls, fn(call) {
          case call.name == name {
            True -> Ok(call.id)
            False -> Error(Nil)
          }
        })
      Catalog(..catalog, offered: catalog.next, searches:, started: [])
    }
    domain.Dispatched(id) ->
      case list.contains(catalog.searches, id) {
        True -> Catalog(..catalog, started: [id, ..catalog.started])
        False -> catalog
      }
    domain.Said(ports.ToolResult(id, content, None)) ->
      case list.contains(catalog.started, id) {
        False -> catalog
        True ->
          case json.parse(content, decode.list(decode.string)) {
            Ok(names) -> list.fold(names, catalog, load)
            Error(_) -> catalog
          }
      }
    domain.Said(ports.User(_))
    | domain.Said(ports.System(_))
    | domain.Said(ports.ToolResult(_, _, Some(_)))
    | domain.Held(_) -> catalog
  }
}

fn load(catalog: Catalog, name: String) -> Catalog {
  case dict.get(catalog.unloaded, name) {
    Error(_) -> catalog
    Ok(tool) ->
      Catalog(
        ..catalog,
        next: list.append(catalog.next, [tool]),
        unloaded: dict.delete(catalog.unloaded, name),
      )
  }
}

/// Real calls stay in their original batch and use the ordinary executor.
pub fn execute(
  catalog: Catalog,
  all: List(Tool),
  batch: List(ports.ToolCall),
  run: fn(List(ports.ToolCall)) -> List(tools.ToolReport),
) -> List(tools.ToolReport) {
  let #(local, external) = case catalog.search {
    None -> #([], batch)
    Some(name) -> list.partition(batch, fn(call) { call.name == name })
  }
  let reports = case external {
    [] -> []
    _ -> run(external)
  }
  list.fold(local, reports, fn(acc, call) { [search(all, call), ..acc] })
}

fn search(all: List(Tool), call: ports.ToolCall) -> tools.ToolReport {
  let query = decode.at(["query"], decode.string) |> decode.map(string.trim)
  case json.parse(call.arguments, query) {
    Error(_) | Ok("") ->
      tools.Errored(call.id, "Provide a non-empty query string.")
    Ok(text) -> {
      let names = case list.find(all, fn(tool) { tool.name == text }) {
        Ok(_) -> [text]
        Error(_) -> {
          let words =
            string.lowercase(text)
            |> string.split(" ")
            |> list.filter(fn(word) { word != "" })
          matches(all, words, limit)
        }
      }
      tools.Returned(call.id, json.to_string(json.array(names, json.string)))
    }
  }
}

fn matches(all: List(Tool), words: List(String), left: Int) -> List(String) {
  case all, left {
    [], _ | _, 0 -> []
    [tool, ..rest], _ -> {
      let text = string.lowercase(tool.name <> " " <> tool.description)
      case list.all(words, string.contains(text, _)) {
        True -> [tool.name, ..matches(rest, words, left - 1)]
        False -> matches(rest, words, left)
      }
    }
  }
}
