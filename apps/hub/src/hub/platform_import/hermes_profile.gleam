//// What is read from the archive of a profile of Hermes: the skills that the
//// person or their agent made, what the agent remembers, `SOUL.md`, the
//// scheduled jobs, and the names of the settings, which are not taken. The
//// skills that come with Hermes are left. Pure.

import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import skill_hub

/// A skill of the profile: the files of its directory, with paths inside of it.
pub type Skill {
  Skill(directory: String, entries: List(skill_hub.Entry))
}

pub type Profile {
  Profile(
    skills: List(Skill),
    /// How many skills of Hermes itself were left.
    bundled: Int,
    /// What the agent noted and what it knows of the person, one each.
    memory: List(String),
    /// `SOUL.md`.
    soul: Option(Soul),
    /// The text of `cron/jobs.json`.
    jobs: Option(String),
    /// The names of the settings of `config.yaml`, never their values.
    settings: List(String),
    /// The `timezone` of `config.yaml`.
    zone: Option(String),
    /// The files of the `scripts` of the profile, which its jobs run.
    scripts: List(String),
    /// Links where the import looks for files: none is followed.
    links: List(String),
    /// There is a `config.yaml` in which no setting can be read.
    unread_settings: Bool,
  )
}

pub type Soul {
  Soul(text: String)
  NotText
}

/// SHA-256 of the texts of `SOUL.md` that Hermes writes by itself, from
/// `hermes_cli/default_soul.py`: they say nothing about the person.
const starter_souls = [
  "36c1f5a2e92cd1d018311eaf4c8f1e8886672eae78212e033c681d0e3d5d506f",
  "82fa3438d86f8b95c6e96be89d853c8b561b3e6973ed61c90e70e0231dd24a7e",
  "6bc146a50e8fe3bd555e89a77e93af1f781cece8cf549f0d7a02ee2389811c72",
  "2765a846e1bb371d78d3b93b403dfb0f8d1ba1a9895edb5f608367abfe81194d",
  "731f9a403cdc6a5c5c0e5c956a9238f54dae8b6e253bc29f9e47efb38eb6081a",
]

/// Whether Hermes wrote this text itself.
pub fn starter_soul(text: String) -> Bool {
  let text = case string.replace(text, "\r\n", "\n") {
    "\u{FEFF}" <> rest -> rest
    other -> other
  }
  let hash =
    crypto.hash(crypto.Sha256, <<string.trim(text):utf8>>)
    |> bit_array.base16_encode
    |> string.lowercase
  list.contains(starter_souls, hash)
}

/// Between two entries of a memory file of Hermes.
const delimiter = "\n§\n"

/// The paths of an archive of `hermes profile export` begin with the name of the
/// profile. One that a person packed themselves may begin with `skills`.
pub fn read(
  files: List(#(String, BitArray)),
  links links: List(String),
) -> Profile {
  // A profile with the name of a part: all of the archive is below the name.
  let named =
    list.all(files, fn(file) { string.starts_with(file.0, "scripts/") })
    && list.any(files, fn(file) {
      case string.split(file.0, "/") {
        [_, second, ..] -> list.contains(parts, second)
        _ -> False
      }
    })
  let files = list.map(files, fn(file) { #(inside(file.0, named), file.1) })
  let links =
    list.map(links, inside(_, named))
    |> list.filter(fn(path) {
      let first = string.split(path, "/") |> list.first |> result.unwrap("")
      list.contains(parts, first)
    })
    |> list.sort(string.compare)
  let text = fn(wanted) {
    list.key_find(files, wanted)
    |> result.try(bit_array.to_string)
    |> result.unwrap("")
  }
  let bundled = manifest(text("skills/.bundled_manifest"))
  let roots =
    list.filter_map(files, fn(file) {
      case string.split(file.0, "/") {
        ["skills", ..rest] ->
          case list.reverse(rest) {
            ["SKILL.md", ..parents] -> Ok(list.reverse(parents))
            _ -> Error(Nil)
          }
        _ -> Error(Nil)
      }
    })
    // Hidden directories hold the archive and the hub of skills.
    |> list.filter(fn(root) {
      root != [] && !list.any(root, string.starts_with(_, "."))
    })
  let #(taken, left_bundled) =
    list.partition(roots, fn(root) {
      let directory = "skills/" <> string.join(root, "/")
      let name =
        front_name(text(directory <> "/SKILL.md"))
        |> option.lazy_unwrap(fn() {
          list.last(root) |> result.unwrap(directory)
        })
      !set.contains(bundled, name)
    })
  let skills =
    list.map(taken, fn(root) {
      let directory = "skills/" <> string.join(root, "/")
      let own =
        list.filter_map(files, fn(file) {
          case string.starts_with(file.0, directory <> "/") {
            True -> Ok(skill_hub.file_entry(file.0, file.1))
            False -> Error(Nil)
          }
        })
      Skill(directory:, entries: own)
    })
  let memory =
    ["memories/USER.md", "memories/MEMORY.md"]
    |> list.flat_map(fn(path) {
      string.replace(text(path), "\r\n", "\n") |> string.split(delimiter)
    })
    |> list.map(string.trim)
    |> list.filter(fn(entry) { entry != "" })
    |> list.unique
  let there = fn(wanted) {
    case list.key_find(files, wanted) {
      Ok(_) -> Some(text(wanted))
      Error(Nil) -> None
    }
  }
  let config = top_settings(text("config.yaml"))
  let zone =
    list.key_find(config, "timezone")
    |> result.map(plain_value)
    |> option.from_result
    |> option.then(fn(zone) {
      case zone {
        "" | "~" | "null" | "Null" | "NULL" -> None
        _ -> Some(zone)
      }
    })
  let scripts =
    list.map(files, fn(file) { file.0 })
    |> list.filter(string.starts_with(_, "scripts/"))
    |> list.sort(string.compare)
  Profile(
    skills:,
    bundled: list.length(left_bundled),
    memory:,
    soul: list.key_find(files, "SOUL.md")
      |> option.from_result
      |> option.map(fn(bytes) {
        case bit_array.to_string(bytes) {
          Ok(text) -> Soul(text)
          Error(_) -> NotText
        }
      }),
    jobs: there("cron/jobs.json"),
    settings: list.map(config, fn(setting) { setting.0 }),
    zone:,
    scripts:,
    links:,
    unread_settings: config == []
      && list.key_find(files, "config.yaml") != Error(Nil),
  )
}

/// The names at the left edge of a YAML file with what follows: its settings.
fn top_settings(config: String) -> List(#(String, String)) {
  let letters =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"
  string.split(string.replace(config, "\r\n", "\n"), "\n")
  |> list.filter_map(fn(line) {
    use #(name, value) <- result.try(string.split_once(line, ":"))
    case
      name != ""
      && list.all(string.to_graphemes(name), string.contains(letters, _))
    {
      True -> Ok(#(name, value))
      False -> Error(Nil)
    }
  })
}

/// The value of a setting of one line, without quotes and comment.
fn plain_value(value: String) -> String {
  let value = case string.split_once(value, " #") {
    Ok(#(before, _)) -> before
    Error(Nil) -> value
  }
  string.trim(value)
  |> string.replace("\"", "")
  |> string.replace("'", "")
}

const parts = ["skills", "memories", "cron", "scripts", "SOUL.md", "config.yaml"]

/// The path without the name of the profile. `scripts` is both a part of a
/// profile and a name that a profile may have: `named` says it is the name.
fn inside(path: String, named: Bool) -> String {
  let path = case path {
    "./" <> rest -> rest
    _ -> path
  }
  case string.split_once(path, "/") {
    Ok(#(first, rest)) ->
      case list.contains(parts, first) && !{ named && first == "scripts" } {
        True -> path
        False -> rest
      }
    Error(Nil) -> path
  }
}

/// `.bundled_manifest` has a line `name:hash` for each skill of Hermes.
fn manifest(text: String) -> Set(String) {
  string.split(text, "\n")
  |> list.map(fn(line) {
    let line = string.trim(line)
    case string.split_once(line, ":") {
      Ok(#(name, _)) -> name
      Error(Nil) -> line
    }
  })
  |> list.filter(fn(name) { name != "" })
  |> set.from_list
}

/// The `name` of the front matter.
fn front_name(text: String) -> Option(String) {
  case string.split(string.replace(text, "\r\n", "\n"), "\n") {
    ["---", ..lines] ->
      list.take_while(lines, fn(line) { line != "---" })
      |> list.find_map(fn(line) {
        case line {
          "name:" <> name -> Ok(string.trim(name))
          _ -> Error(Nil)
        }
      })
      |> option.from_result
    _ -> None
  }
}
