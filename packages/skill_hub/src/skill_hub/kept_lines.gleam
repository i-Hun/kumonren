//// No line of Markdown is lost: every non-blank old line is still there, or is
//// listed as merged or removed. The only lines that are exempt are the `---`
//// delimiters of the front matter of `SKILL.md` and, for a skill that is
//// merged into another, the `name:` line there. A block of lines stays
//// together, in order and under its section headings, so that moved text keeps
//// its meaning.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import skill_curation.{type Merged, type Rejection, type Removed, Rejection}
import skill_hub/domain.{type File}

pub const instructions = "SKILL.md"

pub fn markdown(file: File) -> Bool {
  string.ends_with(string.lowercase(file.path), ".md")
}

fn lines(text: String) -> List(String) {
  string.split(text, "\n")
  |> list.map(string.trim_end)
  |> list.filter(fn(line) { line != "" })
}

fn kept(files: List(File)) -> Set(String) {
  set.from_list(list.flat_map(files, fn(file) { lines(file.text) }))
}

/// Lines that belong together and where they are: the titles of all headings
/// above them, outermost first, and the same without a mere title of the file.
type Block {
  Block(path: List(String), section: List(String), lines: List(String))
}

/// What a line of `=` or `-` would follow: only text can be a heading.
type Paragraph {
  Empty
  Text(List(String))
  /// A list, a quote, a table or indented code: a rule may follow, no heading.
  Unheaded
}

/// The text read so far. `done` has each block with the headings above it, by
/// level and title; `block` is reversed.
type Scan {
  Scan(
    done: List(#(List(#(Int, String)), List(String))),
    under: List(#(Int, String)),
    block: List(String),
    fence: Option(String),
    paragraph: Paragraph,
    first_level: Int,
  )
}

/// The front matter of a `SKILL.md` and the rest.
fn parts(file: File) -> #(List(String), String) {
  let split = case file.path == instructions {
    True -> string.split_once(file.text, "---\n")
    False -> Error(Nil)
  }
  case split {
    Ok(#("", rest)) ->
      case string.split_once(rest, "\n---") {
        Ok(#(front, body)) -> #(lines(front), body)
        Error(Nil) -> #([], file.text)
      }
    _ -> #([], file.text)
  }
}

/// A heading ends a block, and so does a blank line if `at_blank`. A fenced
/// code block and front matter have neither. With `titled`, a heading of the
/// first level is a mere title, and no section, if the file has exactly one.
fn blocks(text: String, at_blank: Bool, titled titled: Bool) -> List(Block) {
  let #(front, rest) =
    string.split(text, "\n")
    |> list.map(string.trim_end)
    |> front_matter
  let start = Scan([], [], list.reverse(front), None, Empty, 0)
  let scan =
    list.fold(rest, start, fn(scan, line) { step(scan, line, at_blank) })
  list.reverse(close(scan).done)
  |> list.map(fn(block) {
    let #(under, lines) = block
    let titles = fn(under: List(#(Int, String))) {
      list.map(under, fn(one) { one.1 })
    }
    let section = case titled && scan.first_level == 1 {
      True -> list.filter(under, fn(one) { one.0 > 1 })
      False -> under
    }
    Block(titles(under), titles(section), lines)
  })
}

/// The lines between `---` at the very start, none of them blank, and the rest.
fn front_matter(all: List(String)) -> #(List(String), List(String)) {
  case all {
    ["---", ..after] -> {
      let #(inside, rest) =
        list.split_while(after, fn(line) { line != "---" && line != "" })
      case rest {
        ["---", ..rest] -> #(list.flatten([["---"], inside, ["---"]]), rest)
        _ -> #([], all)
      }
    }
    _ -> #([], all)
  }
}

fn step(scan: Scan, line: String, at_blank: Bool) -> Scan {
  let plain = fn(fence, paragraph) {
    Scan(..scan, block: [line, ..scan.block], fence:, paragraph:)
  }
  case line, scan.fence {
    "", Some(_) -> scan
    "", None ->
      case at_blank {
        True -> Scan(..close(scan), paragraph: Empty)
        False -> Scan(..scan, paragraph: Empty)
      }
    _, Some(mark) ->
      case string.starts_with(string.trim_start(line), mark) {
        True -> plain(None, Empty)
        False -> plain(scan.fence, Empty)
      }
    _, None ->
      case opening(line), heading(line) {
        Some(mark), _ -> plain(Some(mark), Empty)
        None, Some(#(level, title)) -> headed(scan, level, title)
        None, None -> text_line(scan, line)
      }
  }
}

/// A line of text, or the underline that makes a heading of the text above it.
fn text_line(scan: Scan, line: String) -> Scan {
  let above = case scan.paragraph {
    Text(above) -> above
    Empty | Unheaded -> []
  }
  case underline(line), above {
    Some(level), [_, ..] -> {
      let title =
        list.reverse(above) |> list.map(string.trim) |> string.join(" ")
      let block = list.drop(scan.block, list.length(above))
      headed(Scan(..scan, block:), level, title)
    }
    Some(_), [] | None, _ ->
      Scan(
        ..scan,
        block: [line, ..scan.block],
        paragraph: continued(scan.paragraph, line),
      )
  }
}

fn close(scan: Scan) -> Scan {
  case scan.block {
    [] -> scan
    block ->
      Scan(
        ..scan,
        done: [#(scan.under, list.reverse(block)), ..scan.done],
        block: [],
      )
  }
}

fn headed(scan: Scan, level: Int, title: String) -> Scan {
  let scan = close(scan)
  let above = list.take_while(scan.under, fn(one) { one.0 < level })
  let first_level = case level {
    1 -> scan.first_level + 1
    _ -> scan.first_level
  }
  Scan(
    ..scan,
    under: list.append(above, [#(level, title)]),
    paragraph: Empty,
    first_level:,
  )
}

fn continued(paragraph: Paragraph, line: String) -> Paragraph {
  use <- bool.guard(rule(line), Empty)
  case paragraph {
    Unheaded -> Unheaded
    Empty ->
      case marked(line) || indented(line) {
        True -> Unheaded
        False -> Text([line])
      }
    Text(above) ->
      case marked(line) {
        True -> Unheaded
        False -> Text([line, ..above])
      }
  }
}

fn indented(line: String) -> Bool {
  string.starts_with(line, "    ") || string.starts_with(line, "\t")
}

/// The start of a list item, a quote or a row of a table.
fn marked(line: String) -> Bool {
  let line = string.trim_start(line)
  let numbered = fn(mark) {
    case string.split_once(line, mark) {
      Ok(#(number, _)) -> result.is_ok(int.parse(number))
      Error(Nil) -> False
    }
  }
  list.any(["- ", "* ", "+ ", ">", "|"], string.starts_with(line, _))
  || numbered(". ")
  || numbered(") ")
}

/// A horizontal rule.
fn rule(line: String) -> Bool {
  let marks = string.replace(line, " ", "")
  string.length(marks) >= 3
  && list.any(["-", "*", "_"], fn(mark) {
    string.replace(marks, mark, "") == ""
  })
}

/// The fence that opens a code block here.
fn opening(line: String) -> Option(String) {
  let line = string.trim_start(line)
  case list.find(["```", "~~~"], string.starts_with(line, _)) {
    Ok(fence) -> {
      let mark = string.slice(fence, 0, 1)
      string.to_graphemes(line)
      |> list.take_while(fn(one) { one == mark })
      |> string.concat
      |> Some
    }
    Error(Nil) -> None
  }
}

/// The level that a setext underline gives to the text above it.
fn underline(line: String) -> Option(Int) {
  use <- bool.guard(indented(line), None)
  let marks = string.trim(line)
  case marks {
    "" -> None
    _ ->
      case string.replace(marks, "=", ""), string.replace(marks, "-", "") {
        "", _ -> Some(1)
        _, "" -> Some(2)
        _, _ -> None
      }
  }
}

fn heading(line: String) -> Option(#(Int, String)) {
  use <- bool.guard(indented(line), None)
  case string.split_once(string.trim_start(line), " ") {
    Ok(#(marks, title)) ->
      case marks != "" && string.replace(marks, "#", "") == "" {
        True -> Some(#(string.length(marks), string.trim(title)))
        False -> None
      }
    Error(Nil) -> None
  }
}

/// The same section, or the whole path kept, where a title of one file is a
/// section of the other.
fn same_place(old: Block, new: Block) -> Bool {
  new.section == old.section || new.path == old.section || new.path == old.path
}

fn contains_run(within: List(String), run: List(String)) -> Bool {
  list.take(within, list.length(run)) == run
  || case within {
    [] -> False
    [_, ..rest] -> contains_run(rest, run)
  }
}

/// The lines of a block without those that are listed as merged or removed,
/// cut where one of those was.
fn runs(block: List(String), exempt: fn(String) -> Bool) -> List(List(String)) {
  list.chunk(block, exempt)
  |> list.filter(fn(chunk) {
    case chunk {
      [first, ..] -> !exempt(first)
      [] -> False
    }
  })
}

pub fn nothing_lost(
  name: String,
  sources: List(#(String, List(File))),
  files: List(File),
  merged merged: List(Merged),
  removed removed: List(Removed),
  inventory inventory: String,
) -> Result(Nil, Rejection) {
  let present = kept(list.filter(files, markdown))
  let text = list.map(files, fn(file) { file.text }) |> string.join("\n")
  let shown = fn(evidence) {
    string.trim(evidence) != ""
    && {
      string.contains(text, evidence) || string.contains(inventory, evidence)
    }
  }
  let listed = fn(line) {
    let same = fn(other) { string.trim(other) == string.trim(line) }
    list.any(merged, fn(one) {
      same(one.old)
      && string.trim(one.new) != ""
      && string.contains(text, one.new)
    })
    || list.any(removed, fn(one) {
      same(one.line) && string.trim(one.reason) != "" && shown(one.evidence)
    })
  }
  let accounted = fn(line) { set.contains(present, line) || listed(line) }
  // The title of a linked file that was there before says what its lines are
  // about. That of `SKILL.md`, or of a new file, is only a title.
  let older =
    list.flat_map(sources, fn(source) { source.1 })
    |> list.map(fn(file) { file.path })
    |> list.filter(fn(path) { path != instructions })
  let written =
    list.filter(files, markdown)
    |> list.flat_map(fn(file) {
      let titled = !list.contains(older, file.path)
      blocks(parts(file).1, False, titled:)
    })
  let lost =
    list.flat_map(sources, fn(source) {
      list.filter(source.1, markdown)
      |> list.flat_map(fn(file) {
        let #(front, body) = parts(file)
        let front = case source.0 == name {
          True -> front
          False ->
            list.filter(front, fn(line) { !string.starts_with(line, "name:") })
        }
        let body_lines = case front {
          [] -> lines(body)
          _ -> list.append(front, lines(body))
        }
        let gone = list.filter(body_lines, fn(line) { !accounted(line) })
        use <- bool.guard(gone != [], gone)
        blocks(body, True, titled: file.path == instructions)
        |> list.flat_map(fn(block) {
          runs(block.lines, listed)
          |> list.filter(fn(run) {
            !list.any(written, fn(new) {
              same_place(block, new) && contains_run(new.lines, run)
            })
          })
          |> list.flatten
        })
      })
    })
  case lost {
    [] -> Ok(Nil)
    _ ->
      Error(Rejection(
        "lines would be lost or torn from their block or section: "
        <> string.join(list.take(lost, 10), " | "),
      ))
  }
}

/// Lines that are now in another file than before.
pub fn moved(
  sources: List(#(String, List(File))),
  files: List(File),
) -> List(String) {
  use source <- list.flat_map(sources)
  use file <- list.flat_map(source.1)
  let stayed = case list.find(files, fn(new) { new.path == file.path }) {
    Ok(new) -> set.from_list(lines(new.text))
    Error(Nil) -> set.new()
  }
  lines(file.text)
  |> list.filter_map(fn(line) {
    use <- bool.guard(set.contains(stayed, line), Error(Nil))
    list.find(files, fn(new) { list.contains(lines(new.text), line) })
    |> result.map(fn(new) { file.path <> " -> " <> new.path <> ": " <> line })
  })
}
