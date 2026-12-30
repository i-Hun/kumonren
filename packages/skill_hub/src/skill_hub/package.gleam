//// Reads an outside package: which directories are skills, what stays out and
//// which remote MCP servers it names. Pure. A package is data: nothing of it
//// is run, and what a skill may not hold does not reach its draft.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import skill_hub/bundle
import skill_hub/check
import skill_hub/domain.{type File, File}
import skill_hub/front_matter
import skill_hub/outside.{
  type Content, type Entry, type LeftOut, type Package, type Packaged, Entry,
  Escape, LeftOut, Link, NothingToImport, Package, Packaged, Regular, SameFile,
  TooManySkills, UnreadablePath,
}
import skill_hub/package/servers

const skill_limit = 50

/// The limit of a stored version, in bytes of its text.
const text_limit = 1_048_576

const file_limit = 100

/// In bytes. A longer path is in no honest package, and it goes into reports.
const path_limit = 500

const scripts = [
  "sh", "bash", "zsh", "py", "js", "mjs", "cjs", "ts", "rb", "pl", "php", "lua",
  "ps1", "bat", "cmd", "exe", "so", "dll", "jar", "wasm",
]

/// Why a directory with `SKILL.md` makes no skill.
type NoSkill {
  UnreadableInstructions
  NoName
  TooManyFiles
  TooLarge
}

/// Bytes that the database cannot keep as text.
type NotText {
  NotText
}

/// `under` takes only what is in this directory of the package, "" for all.
pub fn read(
  entries: List(Entry),
  under under: String,
) -> Result(Package, outside.PackageRefusal) {
  use entries <- result.try(safe(entries))
  let entries = within(entries, under)
  let #(servers, local) = servers.read(entries)
  // The directory that the caller named is the name of a skill at its top.
  let top = list.last(string.split(under, "/")) |> result.unwrap("")
  let roots =
    list.filter_map(entries, fn(entry) {
      case list.reverse(string.split(entry.path, "/")) {
        ["SKILL.md", ..parents] -> Ok(string.join(list.reverse(parents), "/"))
        _ -> Error(Nil)
      }
    })
    // The deepest first, so that a file goes to the nearest skill.
    |> list.sort(fn(a, b) { int.compare(string.length(b), string.length(a)) })
  use <- bool.guard(
    when: list.length(roots) > skill_limit,
    return: Error(TooManySkills(skill_limit)),
  )
  let loose =
    list.filter(entries, fn(entry) {
      root_of(roots, entry.path) == None && !is_manifest(entry.path)
    })
  let outside =
    list.map(loose, fn(entry) {
      let reason = refused(entry.path, entry.content)
      LeftOut(entry.path, option.unwrap(reason, "outside_skill"))
    })
  let #(skills, left_out) =
    list.sort(roots, string.compare)
    |> list.fold(#([], list.append(local, outside)), fn(taken, root) {
      let #(skills, left_out) = taken
      let #(skill, more) = skill(entries, roots, root, top)
      let left_out = list.append(left_out, more)
      case skill {
        Error(reason) -> #(skills, [
          LeftOut(path(root, "SKILL.md"), reason_word(reason)),
          ..left_out
        ])
        Ok(skill) ->
          case
            list.any(skills, fn(other: Packaged) { other.name == skill.name })
          {
            True -> #(skills, [
              LeftOut(path(root, "SKILL.md"), "same_name"),
              ..left_out
            ])
            False -> #([skill, ..skills], left_out)
          }
      }
    })
  let left_out =
    list.sort(left_out, fn(a, b) { string.compare(a.path, b.path) })
  case skills, servers {
    [], [] -> Error(NothingToImport(left_out))
    _, _ -> Ok(Package(list.reverse(skills), left_out, servers))
  }
}

/// One basic text skill at the root of the part that was read.
pub fn is_plain_skill(package: Package, name: String) -> Bool {
  let Package(skills, left_out, servers) = package
  case skills, left_out, servers {
    [Packaged(found, "", [File("SKILL.md", _) as file])], [], []
      if found == name
    ->
      check.problems(file) == []
      && case front_matter.read_basic(file.text) {
        Ok(card) -> card.name == name
        Error(_) -> False
      }
    _, _, _ -> False
  }
}

/// Refuses the whole package: an honest one has no such path.
fn safe(entries: List(Entry)) -> Result(List(Entry), outside.PackageRefusal) {
  use #(entries, _) <- result.map(
    list.try_fold(entries, #([], set.new()), fn(taken, entry) {
      let #(entries, seen) = taken
      let clean = case entry.path {
        "./" <> rest -> rest
        other -> other
      }
      // Such a path would be stored and shown as part of the report.
      use <- bool.guard(
        when: bit_array.byte_size(bit_array.from_string(clean)) > path_limit
          || domain.hidden_character(clean) != None
          || string.contains(clean, "\n")
          || string.contains(clean, "\r")
          || string.contains(clean, "\t"),
        return: Error(UnreadablePath),
      )
      let parts = string.split(clean, "/")
      let escapes =
        string.contains(clean, "\\")
        || string.contains(clean, "\u{0}")
        || list.any(parts, fn(part) {
          part == "" || part == ".." || part == "."
        })
        || is_drive(clean)
      use <- bool.guard(when: escapes, return: Error(Escape(entry.path)))
      use <- bool.guard(
        when: set.contains(seen, clean),
        return: Error(SameFile(entry.path)),
      )
      Ok(#([Entry(..entry, path: clean), ..entries], set.insert(seen, clean)))
    }),
  )
  list.reverse(entries)
}

fn is_drive(path: String) -> Bool {
  string.slice(path, 1, 1) == ":"
}

fn within(entries: List(Entry), under: String) -> List(Entry) {
  case under {
    "" -> entries
    _ ->
      list.filter_map(entries, fn(entry) {
        case string.starts_with(entry.path, under <> "/") {
          True ->
            Ok(
              Entry(
                ..entry,
                path: string.drop_start(entry.path, string.length(under) + 1),
              ),
            )
          False -> Error(Nil)
        }
      })
  }
}

fn root_of(roots: List(String), path: String) -> Option(String) {
  list.find(roots, fn(root) {
    root == "" || string.starts_with(path, root <> "/")
  })
  |> option.from_result
}

fn path(root: String, name: String) -> String {
  case root {
    "" -> name
    _ -> root <> "/" <> name
  }
}

/// Read for the MCP servers, and no part of a skill.
fn is_manifest(path: String) -> Bool {
  case list.reverse(string.split(path, "/")) {
    [".mcp.json", ..] -> True
    [_, ".claude-plugin", ..] -> True
    _ -> False
  }
}

fn skill(
  entries: List(Entry),
  roots: List(String),
  root: String,
  top: String,
) -> #(Result(Packaged, NoSkill), List(LeftOut)) {
  let own =
    list.filter(entries, fn(entry) {
      root_of(roots, entry.path) == Some(root) && !is_manifest(entry.path)
    })
  let #(files, left_out) =
    list.fold(own, #([], []), fn(taken, entry) {
      let #(files, left_out) = taken
      let relative = case root {
        "" -> entry.path
        _ -> string.drop_start(entry.path, string.length(root) + 1)
      }
      let left = fn(reason) {
        #(files, [LeftOut(entry.path, reason), ..left_out])
      }
      case refused(relative, entry.content), text(entry.content) {
        Some(reason), Ok(_) | Some(reason), Error(NotText) -> left(reason)
        None, Ok(text) -> #([File(relative, text), ..files], left_out)
        None, Error(NotText) -> left("not_text")
      }
    })
  let skill = {
    use instructions <- result.try(
      list.find(files, fn(file) { file.path == "SKILL.md" })
      |> result.replace_error(UnreadableInstructions),
    )
    use name <- result.try(
      name(instructions, case root {
        "" -> top
        _ -> root
      }),
    )
    use <- bool.guard(
      when: list.length(files) > file_limit,
      return: Error(TooManyFiles),
    )
    use <- bool.guard(
      when: bit_array.byte_size(bit_array.from_string(bundle.encode(files)))
        > text_limit,
      return: Error(TooLarge),
    )
    Ok(Packaged(name:, root:, files: list.reverse(files)))
  }
  #(skill, left_out)
}

/// The name that the fields give, else the name of the directory. The usual
/// check still compares the two when the draft goes to review.
fn name(instructions: File, root: String) -> Result(String, NoSkill) {
  let written =
    front_matter.name(instructions.text)
    |> option.lazy_or(fn() {
      list.last(string.split(root, "/")) |> option.from_result
    })
  case written {
    Some(name) ->
      case front_matter.is_name(name) {
        True -> Ok(name)
        False -> Error(NoName)
      }
    None -> Error(NoName)
  }
}

fn reason_word(reason: NoSkill) -> String {
  case reason {
    UnreadableInstructions -> "unreadable_instructions"
    NoName -> "no_name"
    TooManyFiles -> "too_many_files"
    TooLarge -> "too_large"
  }
}

/// UTF-8 without the zero character, which the database cannot keep.
fn plain(bytes: BitArray) -> Result(String, NotText) {
  use text <- result.try(
    bit_array.to_string(bytes) |> result.replace_error(NotText),
  )
  case string.contains(text, "\u{0}") {
    True -> Error(NotText)
    False -> Ok(text)
  }
}

fn text(content: Content) -> Result(String, NotText) {
  case content {
    Regular(bytes) ->
      bit_array.to_string(bytes) |> result.replace_error(NotText)
    Link -> Error(NotText)
  }
}

/// Why a file cannot be part of a skill. A text with a hidden character stays
/// in the draft: the check shows it to the people who review.
fn refused(path: String, content: Content) -> Option(String) {
  let parts = string.split(path, "/")
  let ending = case list.reverse(string.split(path, ".")) {
    [ending, _, ..] -> string.lowercase(ending)
    _ -> ""
  }
  let script =
    list.contains(parts, "scripts")
    && !list.contains(check.formats, ending)
    || list.contains(scripts, ending)
  let hook =
    list.contains(parts, "hooks") || list.last(parts) == Ok("hooks.json")
  let shebang = case content {
    Regular(<<"#!":utf8, _:bytes>>) -> True
    Regular(_) | Link -> False
  }
  case content {
    Link -> Some("link")
    Regular(_) if hook -> Some("hook")
    Regular(_) if script || shebang -> Some("script")
    Regular(bytes) ->
      // The size first: reading a large file as text costs much memory.
      case bit_array.byte_size(bytes) > text_limit, plain(bytes) {
        True, Ok(_) | True, Error(NotText) -> Some("too_large")
        False, Error(NotText) -> Some("not_text")
        False, Ok(text) ->
          case check.problems(File(path, text)) {
            [domain.HiddenCharacter(_), ..] | [] -> None
            [domain.BadPath, ..] -> Some("bad_path")
            [domain.EmptyFile, ..] -> Some("empty")
            [_, ..] -> Some("format")
          }
      }
  }
}
