//// Slice: the tools that answer a question of the model, best first. Their
//// schemas are not here: hundreds of them would fill the context.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import mcp_hub/catalog
import mcp_hub/find_tools/ranking
import mcp_hub/offered
import mcp_hub/ports

/// `text` is the question of the model in its own words.
pub type Command {
  /// `scopes` are those whose records the person may use.
  Command(scopes: List(String), person: String, text: String)
}

/// A tool in the list, without its schema.
pub type Found {
  Found(
    /// `server/tool`, the way the model names it.
    reference: String,
    /// Its beginning, when it is long.
    description: String,
    mode: catalog.Mode,
    /// The name of its server, when it wants a key of the person and has none.
    not_connected: Option(String),
  )
}

const found_limit = 8

/// Characters of a description. The whole one comes with the schema.
const description_limit = 300

/// At most eight tools. A server whose text cannot be read is reported and left
/// out.
pub fn handle(
  store: ports.Catalog,
  keys: ports.Keys,
  command: Command,
  report: fn(String) -> Nil,
) -> Result(Option(List(Found)), ports.StoreError) {
  let words = ranking.words(command.text)
  let which = fn(entry: catalog.Entry) {
    catalog.open_to(entry, command.scopes)
  }
  use servers <- result.try(offered.servers(store, which, report))
  use connected <- result.map(keys.connected(command.person))
  let answers =
    list.flat_map(servers, fn(found) {
      let #(entry, server) = found
      let not_connected = case
        server.key == catalog.Shared
        || list.contains(connected, #(entry.name, server.url))
      {
        True -> None
        False -> Some(entry.name)
      }
      use tool <- list.map(server.tools)
      #(
        ranking.scores(words, entry, server, tool),
        #(string.length(tool.name), describe(entry, tool, not_connected)),
      )
    })
  use <- bool.guard(list.is_empty(answers), None)
  let weights = weights(list.map(answers, fn(answer) { answer.0 }))
  list.map(answers, fn(answer) {
    let weighed = list.map2(answer.0, weights, int.multiply)
    #(int.sum(weighed), answer.1)
  })
  |> list.filter(fn(scored) { scored.0 > 0 })
  |> list.sort(fn(a, b) {
    let #(a_score, #(a_length, a)) = a
    let #(b_score, #(b_length, b)) = b
    // `report` comes before `get_report`.
    int.compare(b_score, a_score)
    |> order.break_tie(int.compare(a_length, b_length))
    |> order.break_tie(string.compare(a.reference, b.reference))
  })
  |> list.take(found_limit)
  |> list.map(fn(scored) { scored.1.1 })
  |> Some
}

/// A word says more when fewer tools have it: `the` is in most of them.
fn weights(scores: List(List(Int))) -> List(Int) {
  let total = list.length(scores)
  list.transpose(scores)
  |> list.map(fn(of_word) { total + 1 - list.count(of_word, fn(s) { s > 0 }) })
}

fn describe(
  entry: catalog.Entry,
  tool: catalog.Tool,
  not_connected: Option(String),
) -> Found {
  let description = case string.length(tool.description) > description_limit {
    True -> string.slice(tool.description, 0, description_limit) <> "…"
    False -> tool.description
  }
  Found(
    reference: catalog.reference(entry.name, tool.name),
    description:,
    mode: tool.mode,
    not_connected:,
  )
}
