//// The check of a skill before it is published. Pure, and the same for every
//// text: whoever sent it, the answer depends only on the files.
////
//// A skill is data. Only text formats are allowed, nothing in it is ever run,
//// and no field of it gives a right.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import skill_hub/bundle
import skill_hub/domain.{
  type Card, type File, type Finding, type Problem, BadPath, EmptyFile, Finding,
  FormatNotAllowed, HiddenCharacter, NoInstructions, NotASkill, OtherName,
  PathTaken, Script, TooManyFiles,
}
import skill_hub/front_matter

const instructions = "SKILL.md"

const file_limit = 100

const path_limit = 200

const path_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_"

/// A list of what is allowed, not of what is dangerous: nobody can name every
/// format that some program would run.
const formats = ["md", "txt", "csv", "tsv", "json", "yaml", "yml", "toml", "xml"]

/// The files of a stored version. A text that is not a skill has no files.
pub fn files(text: String) -> List(File) {
  bundle.decode(text) |> result.unwrap([])
}

/// `name` is the name of the record.
pub fn text(name: String, text: String) -> Result(Card, List(Finding)) {
  case bundle.decode(text) {
    Ok(files) -> all(name, files)
    Error(bundle.NotABundle(_)) | Error(bundle.OtherFormat(_)) ->
      Error([Finding("", NotASkill)])
  }
}

fn all(name: String, files: List(File)) -> Result(Card, List(Finding)) {
  // Nothing else is looked at in a heap of files.
  use <- bool.guard(
    when: list.length(files) > file_limit,
    return: Error([Finding("", TooManyFiles(file_limit))]),
  )
  let findings = list.append(taken(files), list.flat_map(files, file))
  case card(name, files), findings {
    Ok(card), [] -> Ok(card)
    Ok(_), findings -> Error(findings)
    Error(problems), findings ->
      problems
      |> list.map(Finding(instructions, _))
      |> list.append(findings)
      |> Error
  }
}

fn card(name: String, files: List(File)) -> Result(Card, List(Problem)) {
  use file <- result.try(
    list.find(files, fn(file) { file.path == instructions })
    |> result.replace_error([NoInstructions]),
  )
  use card <- result.try(front_matter.read(file.text))
  use <- bool.guard(
    when: card.name != name,
    return: Error([OtherName(card.name)]),
  )
  Ok(card)
}

fn taken(files: List(File)) -> List(Finding) {
  files
  |> list.group(fn(file) { string.lowercase(file.path) })
  |> dict.values
  |> list.filter_map(fn(same) {
    case same {
      [file, _, ..] -> Ok(Finding(file.path, PathTaken))
      _ -> Error(Nil)
    }
  })
  |> list.sort(fn(a, b) { string.compare(a.file, b.file) })
}

fn file(file: File) -> List(Finding) {
  [path(file.path), format(file.path), content(file.text)]
  |> list.filter_map(fn(checked) {
    case checked {
      Ok(Nil) -> Error(Nil)
      Error(problem) -> Ok(Finding(file.path, problem))
    }
  })
}

fn path(path: String) -> Result(Nil, Problem) {
  let parts = string.split(path, "/")
  let directories = list.take(parts, list.length(parts) - 1)
  let good =
    string.length(path) <= path_limit
    && list.all(parts, fn(part) {
      part != ""
      && !string.starts_with(part, ".")
      && list.all(string.to_graphemes(part), string.contains(path_characters, _))
    })
    // A file has a dot, so no file can stand where a directory is needed.
    && !list.any(directories, string.contains(_, "."))
  case good {
    True -> Ok(Nil)
    False -> Error(BadPath)
  }
}

fn format(path: String) -> Result(Nil, Problem) {
  let ending = case list.reverse(string.split(path, ".")) {
    [ending, _, ..] -> string.lowercase(ending)
    _ -> ""
  }
  case list.contains(formats, ending) {
    True -> Ok(Nil)
    False -> Error(FormatNotAllowed)
  }
}

fn content(text: String) -> Result(Nil, Problem) {
  use <- bool.guard(when: string.trim(text) == "", return: Error(EmptyFile))
  use <- bool.guard(when: string.starts_with(text, "#!"), return: Error(Script))
  case domain.hidden_character(text) {
    Some(code) -> Error(HiddenCharacter(code))
    None -> Ok(Nil)
  }
}
