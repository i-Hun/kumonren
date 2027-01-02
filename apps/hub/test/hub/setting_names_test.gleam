//// The list of `setting_names` against the repository.

import gleam/list
import gleam/set.{type Set}
import gleam/string
import setting_names
import simplifile

const root = "../../"

const capitals = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"

/// A name that is used and not listed would be reported to every administrator,
/// and one that is listed and not used would hide a mistake.
pub fn the_list_has_exactly_the_settings_that_are_used_test() -> Nil {
  let listed = set.from_list(setting_names.all)
  let used = used()
  assert sorted(set.difference(used, listed)) == []
  assert sorted(set.difference(listed, used)) == []
  assert setting_names.all == sorted(listed)
}

fn sorted(names: Set(String)) -> List(String) {
  set.to_list(names) |> list.sort(string.compare)
}

fn used() -> Set(String) {
  let sources = {
    use kind <- list.flat_map(["apps", "packages"])
    let assert Ok(names) = simplifile.read_directory(root <> kind)
    list.map(names, fn(name) { kind <> "/" <> name <> "/src" })
  }
  [root <> "deploy", root <> "scripts", root <> "workers"]
  |> list.append(list.map(sources, string.append(root, _)))
  |> list.flat_map(files)
  |> list.flat_map(names)
  |> set.from_list
}

/// Tests and examples of a `.env` may name anything.
fn files(path: String) -> List(String) {
  case simplifile.is_directory(path) {
    Ok(True) -> {
      let assert Ok(names) = simplifile.read_directory(path)
      use name <- list.flat_map(names)
      let left_out =
        list.contains(["node_modules", "build", "setting_names.gleam"], name)
        || list.any(["test", ".env", "__"], string.starts_with(name, _))
        || string.contains(name, "_test")
      case left_out {
        True -> []
        False -> files(path <> "/" <> name)
      }
    }
    Ok(False) | Error(_) -> [path]
  }
}

fn names(path: String) -> List(String) {
  case simplifile.read(path) {
    // A picture or an archive.
    Error(_) -> []
    Ok(text) -> {
      use prefix <- list.flat_map(["KUMONREN_", "SANDBOX_"])
      case string.split(text, prefix) {
        [first, ..rest] -> after(prefix, first, rest, [])
        [] -> []
      }
    }
  }
}

/// `before` is the text before the next place where the prefix stands.
fn after(
  prefix: String,
  before: String,
  rest: List(String),
  found: List(String),
) -> List(String) {
  case rest {
    [] -> found
    [next, ..rest] -> {
      let name = prefix <> leading(next, "")
      let part_of_another = case string.last(before) {
        Ok(character) -> string.contains(capitals, character)
        Error(Nil) -> False
      }
      // A beginning of names, which the code puts together.
      let beginning = string.ends_with(name, "_")
      case part_of_another || beginning {
        True -> after(prefix, next, rest, found)
        False -> after(prefix, next, rest, [name, ..found])
      }
    }
  }
}

fn leading(text: String, taken: String) -> String {
  case string.pop_grapheme(text) {
    Ok(#(character, rest)) ->
      case string.contains(capitals, character) {
        True -> leading(rest, taken <> character)
        False -> taken
      }
    Error(Nil) -> taken
  }
}
