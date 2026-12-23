//// The report files that the operator configured. The hub stores them as
//// immutable documents at start; a turn names them to the engine.

import gleam/list
import gleam/result
import gleam/string
import mcp_hub
import simplifile

/// The name of the document: the file name without `.json`.
pub fn name(path: String) -> String {
  let file = path |> string.split("/") |> list.last |> result.unwrap(path)
  case string.ends_with(file, ".json") {
    True -> string.drop_end(file, 5)
    False -> file
  }
}

pub type PairProblem {
  NotSet(setting: String)
  SameName(setting: String)
}

/// Both or none: a comparison takes two reports. `get` reads a setting.
pub fn pair(
  get: fn(String) -> Result(String, Nil),
  first: String,
  second: String,
) -> Result(List(String), PairProblem) {
  case get(first), get(second) {
    Error(Nil), Error(Nil) -> Ok([])
    Ok(_), Error(Nil) -> Error(NotSet(second))
    Error(Nil), Ok(_) -> Error(NotSet(first))
    Ok(a), Ok(b) ->
      case name(a) == name(b) {
        True -> Error(SameName(second))
        False -> Ok([a, b])
      }
  }
}

pub fn load(
  documents: mcp_hub.DocumentStore,
  paths: List(String),
) -> Result(Nil, String) {
  list.try_each(paths, fn(path) {
    use body <- result.try(
      simplifile.read(path)
      |> result.map_error(fn(error) {
        "report " <> path <> ": " <> simplifile.describe_error(error)
      }),
    )
    mcp_hub.add_document(documents, name: name(path), body:)
    |> result.map(fn(_) { Nil })
    |> result.map_error(fn(refusal) {
      "report " <> path <> ": " <> string.inspect(refusal)
    })
  })
}
