//// Whether the files that a model returned for a rebuild or a merge may
//// replace the old ones. Nothing disappears silently: `kept_lines` checks the
//// text of Markdown, every other file keeps path and bytes.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import skill_curation.{
  type Merged, type Rejection, type Removed, type Report, Rejection, Report,
}
import skill_hub/check
import skill_hub/domain.{type File, File}
import skill_hub/kept_lines

pub type Answer {
  Answer(
    files: List(File),
    merged: List(Merged),
    removed: List(Removed),
    unchecked: List(String),
  )
}

/// The model may wrap its JSON in prose or a fence.
pub fn decode_answer(text: String) -> Result(Answer, Rejection) {
  let file = {
    use path <- decode.field("path", decode.string)
    use text <- decode.field("text", decode.string)
    decode.success(File(path:, text:))
  }
  let answer = {
    use files <- decode.field("files", decode.list(file))
    use merged <- decode.optional_field(
      "merged",
      [],
      decode.list(skill_curation.merged_decoder()),
    )
    use removed <- decode.optional_field(
      "removed",
      [],
      decode.list(skill_curation.removed_decoder()),
    )
    use unchecked <- decode.optional_field(
      "unchecked",
      [],
      decode.list(decode.string),
    )
    decode.success(Answer(files:, merged:, removed:, unchecked:))
  }
  json.parse(object_in(text), answer)
  |> result.replace_error(Rejection(
    "the answer is not the JSON that was asked for",
  ))
}

/// From the first `{` to the last `}`.
pub fn object_in(text: String) -> String {
  case string.split_once(text, "{") {
    Error(Nil) -> text
    Ok(#(_, rest)) ->
      case list.reverse(string.split(rest, "}")) {
        [_, ..before] if before != [] ->
          "{" <> string.join(list.reverse(before), "}") <> "}"
        _ -> text
      }
  }
}

/// `sources` are the old files of each skill with its name; `name` is the
/// skill that the new files become. `target` is the most bytes of `SKILL.md`.
pub fn judge(
  name: String,
  sources: List(#(String, List(File))),
  answer: Answer,
  inventory inventory: String,
  target target: Int,
) -> Result(#(List(File), Report), Rejection) {
  use answer <- result.try(carried(sources, answer))
  let Answer(files:, merged:, removed:, unchecked:) = answer
  use Nil <- result.try(checked(name, files))
  use Nil <- result.try(small(files, target))
  use Nil <- result.try(linked(files))
  use Nil <- result.map(kept_lines.nothing_lost(
    name,
    sources,
    answer.files,
    merged:,
    removed:,
    inventory:,
  ))
  #(
    files,
    Report(
      ..skill_curation.empty_report,
      moved: kept_lines.moved(sources, files),
      merged:,
      removed:,
      unchecked:,
    ),
  )
}

/// The files that are not Markdown are not the model's to write: the old ones
/// are taken as they are, and another text or a new one is refused.
fn carried(
  sources: List(#(String, List(File))),
  answer: Answer,
) -> Result(Answer, Rejection) {
  let old =
    list.flat_map(sources, fn(source) { source.1 })
    |> list.filter(fn(file) { !kept_lines.markdown(file) })
    |> list.unique
  let paths = list.map(old, fn(file) { file.path })
  use <- bool.guard(
    list.length(list.unique(paths)) != list.length(paths),
    Error(Rejection("two skills have different files of one name")),
  )
  let #(written, others) = list.partition(answer.files, kept_lines.markdown)
  case list.find(others, fn(file) { !list.contains(old, file) }) {
    Ok(file) ->
      Error(Rejection(
        file.path <> " is not Markdown and must stay exactly as it was",
      ))
    Error(Nil) -> Ok(Answer(..answer, files: list.append(written, old)))
  }
}

fn checked(name: String, files: List(File)) -> Result(Nil, Rejection) {
  case check.unstored(name, files) {
    [] -> Ok(Nil)
    findings ->
      Error(Rejection(
        "the check refuses the files: "
        <> list.map(findings, fn(finding) {
          let #(code, detail) = domain.describe(finding.problem)
          finding.file <> " " <> code <> " " <> detail
        })
        |> string.join("; "),
      ))
  }
}

fn small(files: List(File), target: Int) -> Result(Nil, Rejection) {
  let large =
    list.any(files, fn(file) {
      file.path == kept_lines.instructions && size(file.text) > target
    })
  bool.guard(
    large,
    Error(Rejection("SKILL.md is larger than the target size")),
    fn() { Ok(Nil) },
  )
}

pub fn size(text: String) -> Int {
  bit_array.byte_size(<<text:utf8>>)
}

fn linked(files: List(File)) -> Result(Nil, Rejection) {
  let paths = set.from_list(list.map(files, fn(file) { file.path }))
  let broken =
    list.flat_map(files, fn(file) {
      list.filter_map(links(file.text), fn(link) {
        case resolve(file.path, link) {
          None -> Error(Nil)
          Some(path) ->
            case set.contains(paths, path) {
              True -> Error(Nil)
              False -> Ok(file.path <> " -> " <> link)
            }
        }
      })
    })
  case broken {
    [] -> Ok(Nil)
    _ -> Error(Rejection("broken links: " <> string.join(broken, ", ")))
  }
}

/// The targets of `[text](target)` and of `[id]: target`.
fn links(text: String) -> List(String) {
  let inline =
    string.split(text, "](")
    |> list.drop(1)
    |> list.filter_map(fn(rest) {
      string.split_once(rest, ")") |> result.map(fn(parts) { parts.0 })
    })
  let references =
    string.split(text, "\n")
    |> list.filter_map(fn(line) {
      let line = string.trim(line)
      use <- bool.guard(!string.starts_with(line, "["), Error(Nil))
      string.split_once(line, "]: ") |> result.map(fn(parts) { parts.1 })
    })
  list.append(inline, references)
  |> list.filter_map(fn(link) {
    case string.split(string.trim(link), " ") {
      [first, ..] -> Ok(first)
      [] -> Error(Nil)
    }
  })
}

/// The path in the bundle that a relative link means; `None` for an address
/// outside it. One that leaves the bundle names no file.
fn resolve(from: String, link: String) -> Option(String) {
  let link = string.replace(string.replace(link, "<", ""), ">", "")
  let path = before(before(link, "#"), "?")
  let scheme =
    string.contains(before(path, "/"), ":") || string.starts_with(path, "//")
  use <- bool.guard(path == "" || scheme, None)
  use <- bool.guard(string.starts_with(path, "/"), Some(path))
  let base = case list.reverse(string.split(from, "/")) {
    [_, ..directories] -> directories
    [] -> []
  }
  let parts =
    list.fold(string.split(path, "/"), base, fn(stack, part) {
      case part, stack {
        ".", _ | "", _ -> stack
        "..", [top, ..rest] if top != ".." -> rest
        _, _ -> [part, ..stack]
      }
    })
  Some(string.join(list.reverse(parts), "/"))
}

fn before(text: String, mark: String) -> String {
  case string.split_once(text, mark) {
    Ok(#(first, _)) -> first
    Error(Nil) -> text
  }
}

/// Groups of similar skills that the model proposes: the name that stays and
/// the names merged into it.
pub fn decode_groups(
  text: String,
  known: List(String),
) -> Result(List(#(String, List(String))), Rejection) {
  let group = {
    use into <- decode.field("into", decode.string)
    use names <- decode.field("names", decode.list(decode.string))
    decode.success(#(into, names))
  }
  let groups = {
    use found <- decode.field("groups", decode.list(group))
    decode.success(found)
  }
  use found <- result.map(
    json.parse(object_in(text), groups)
    |> result.replace_error(Rejection(
      "the answer is not the JSON that was asked for",
    )),
  )
  list.filter_map(found, fn(group) {
    let #(into, names) = group
    let others =
      list.unique(names)
      |> list.filter(fn(name) { name != into && list.contains(known, name) })
    case list.contains(known, into), others {
      True, [_, ..] -> Ok(#(into, others))
      _, _ -> Error(Nil)
    }
  })
}
