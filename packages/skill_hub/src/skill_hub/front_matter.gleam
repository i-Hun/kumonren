//// The fields at the top of `SKILL.md` and `AGENT.md`, between two lines `---`.
//// The names of the fields of a skill follow
//// https://agentskills.io/specification.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import skill_hub/domain.{
  type Card, type Problem, Card, FieldInvalid, FieldMissing, FieldUnknown,
  FrontMatterTooLong, FrontMatterUnreadable, NoFrontMatter,
}
import taffy
import taffy/value.{type YamlValue}

const byte_limit = 16_000

const name_limit = 64

const description_limit = 1024

/// `license` and `compatibility` are read by people only.
const note_limit = 500

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

pub type Fields =
  List(#(String, YamlValue))

/// The card of the skill, or everything that is wrong with the fields.
pub fn read(instructions: String) -> Result(Card, List(Problem)) {
  use #(fields, _) <- result.try(split(instructions))
  card(fields, agent: False, others: option.values(list.map(fields, problem)))
}

/// Distribution skills carry only their name and description.
pub fn read_basic(instructions: String) -> Result(Card, List(Problem)) {
  use #(fields, _) <- result.try(split(instructions))
  let others =
    list.filter_map(fields, fn(field) {
      case field.0 {
        "name" | "description" -> Error(Nil)
        key -> Ok(FieldUnknown(key))
      }
    })
  card(fields, agent: False, others:)
}

/// The name alone, for a skill whose other fields are not right yet.
pub fn name(instructions: String) -> Option(String) {
  case split(instructions) {
    Ok(#(fields, _)) ->
      case list.key_find(fields, "name") {
        Ok(value.String(text)) -> Some(string.trim(text))
        _ -> None
      }
    Error(_) -> None
  }
}

/// The fields and the text below them.
pub fn split(text: String) -> Result(#(Fields, String), List(Problem)) {
  use #(top, below) <- result.try(cut(text) |> result.map_error(list.wrap))
  use fields <- result.map(parse(top) |> result.map_error(list.wrap))
  #(fields, below)
}

/// `others` is what is wrong with the fields that no card needs.
pub fn card(
  fields: Fields,
  agent agent: Bool,
  others others: List(Problem),
) -> Result(Card, List(Problem)) {
  let name = required(fields, "name", is_name)
  let description =
    required(fields, "description", is_text(_, description_limit))
  case name, description, others {
    Ok(name), Ok(description), [] -> Ok(Card(name:, description:, agent:))
    name, description, others ->
      [name, description]
      |> list.filter_map(swap)
      |> list.append(others)
      |> Error
  }
}

fn cut(instructions: String) -> Result(#(String, String), Problem) {
  case string.replace(instructions, "\r\n", "\n") {
    "---\n" <> rest ->
      case string.split_once(rest, "\n---\n") {
        Ok(#(text, below)) ->
          case bit_array.byte_size(bit_array.from_string(text)) > byte_limit {
            True -> Error(FrontMatterTooLong(byte_limit))
            False -> Ok(#(text, below))
          }
        Error(Nil) -> Error(NoFrontMatter)
      }
    _ -> Error(NoFrontMatter)
  }
}

/// No anchors: ten lines with them can grow into gigabytes, and a person would
/// not see what the fields say.
fn parse(text: String) -> Result(Fields, Problem) {
  let limits = taffy.Options(alias_budget: 0, max_depth: 32)
  taffy.parse_with_options(text, limits)
  |> result.try(taffy.validate_unique_keys)
  |> result.replace_error(FrontMatterUnreadable)
  |> result.try(fn(parsed) {
    case parsed {
      value.Mapping(fields) -> Ok(fields)
      _ -> Error(FrontMatterUnreadable)
    }
  })
}

fn required(
  fields: Fields,
  field: String,
  valid: fn(String) -> Bool,
) -> Result(String, Problem) {
  case list.key_find(fields, field) {
    Error(Nil) -> Error(FieldMissing(field))
    Ok(value.String(text)) -> {
      let text = string.trim(text)
      use <- bool.guard(when: !valid(text), return: Error(FieldInvalid(field)))
      Ok(text)
    }
    Ok(_) -> Error(FieldInvalid(field))
  }
}

/// What is wrong with a field that the card does not need, if anything.
fn problem(field: #(String, YamlValue)) -> Option(Problem) {
  let invalid = Some(FieldInvalid(field.0))
  case field {
    #("name", _) | #("description", _) -> None
    #("license", value.String(text)) | #("compatibility", value.String(text)) ->
      case is_text(text, note_limit) {
        True -> None
        False -> invalid
      }
    #("license", _) | #("compatibility", _) -> invalid
    #("metadata", value.Mapping(notes)) ->
      case list.all(notes, fn(note) { is_plain(note.1) }) {
        True -> None
        False -> invalid
      }
    #("metadata", _) -> invalid
    #(name, _) -> Some(FieldUnknown(name))
  }
}

fn is_plain(note: YamlValue) -> Bool {
  case note {
    value.Sequence(_) | value.Mapping(_) -> False
    _ -> True
  }
}

/// YAML can write a hidden character as `\u202e`, so the value is checked too.
fn is_text(text: String, limit: Int) -> Bool {
  text != ""
  && string.length(text) <= limit
  && domain.hidden_character(text) == None
}

/// The rule for the name of a skill, in the address and in its front matter.
pub fn is_name(name: String) -> Bool {
  is_text(name, name_limit)
  && list.all(string.to_graphemes(name), string.contains(name_characters, _))
  && !string.starts_with(name, "-")
  && !string.ends_with(name, "-")
  && !string.contains(name, "--")
}

fn swap(result: Result(a, b)) -> Result(b, a) {
  case result {
    Ok(value) -> Error(value)
    Error(error) -> Ok(error)
  }
}
