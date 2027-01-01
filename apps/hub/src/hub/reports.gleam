//// The report files that the operator configured. The hub stores them as
//// immutable documents at start; a turn names them to the engine.

import gleam/list
import gleam/option.{type Option, None, Some}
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

/// Which of the two settings is wrong. Two files with one name would be one
/// document.
pub type PairProblem {
  NotSet(setting: String)
  SameName(setting: String)
}

/// Why the report at this path is not stored.
pub type LoadError {
  NotRead(path: String, reason: simplifile.FileError)
  NotAdded(path: String, refusal: mcp_hub.Refusal)
}

/// Both or none: a comparison takes two reports. `get` reads a setting, and an
/// empty one is none: Compose cannot leave a setting out on a condition.
pub fn pair(
  get: fn(String) -> Option(String),
  first: String,
  second: String,
) -> Result(List(String), PairProblem) {
  let path = fn(setting) {
    case get(setting) {
      Some("") | None -> None
      Some(path) -> Some(path)
    }
  }
  case path(first), path(second) {
    None, None -> Ok([])
    Some(_), None -> Error(NotSet(second))
    None, Some(_) -> Error(NotSet(first))
    Some(a), Some(b) ->
      case name(a) == name(b) {
        True -> Error(SameName(second))
        False -> Ok([a, b])
      }
  }
}

/// A file that was stored before is no error, unless its text has changed.
pub fn load(
  documents: mcp_hub.DocumentStore,
  paths: List(String),
) -> Result(Nil, LoadError) {
  list.try_each(paths, fn(path) {
    use body <- result.try(
      simplifile.read(path) |> result.map_error(NotRead(path, _)),
    )
    mcp_hub.add_document(documents, name: name(path), body:)
    |> result.map(fn(_) { Nil })
    |> result.map_error(NotAdded(path, _))
  })
}

/// For the log of a start that failed.
pub fn load_error_to_string(error: LoadError) -> String {
  case error {
    NotRead(path:, reason:) ->
      "report " <> path <> ": " <> simplifile.describe_error(reason)
    NotAdded(path:, refusal:) ->
      "report " <> path <> ": " <> string.inspect(refusal)
  }
}
