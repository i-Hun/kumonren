//// An agent that people write for themselves or their team: one file
//// `AGENT.md`, its fields at the top and its instructions below. It works with
//// the tools and skills that it names and with nothing else. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox
import skill_hub/domain.{
  type Agent, type Card, type Problem, Agent, FieldInvalid, FieldUnknown,
  InstructionsTooLong, NoInstructions, ToolUnknown,
}
import skill_hub/front_matter.{type Fields}
import taffy/value

/// The tools of the hub that an agent can name. A name that nothing answers to
/// would look like a right that works.
pub const hub_tools = [
  "ask", "ask_agent", "generate_image", "generate_video", "message_helper",
  "recall", "remember", "sandbox", "send", "split_task", "watch_video",
]

/// They are in every model request of a turn.
const instructions_limit = 32_000

const entries_limit = 50

const server_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

const tool_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."

/// Everything that is wrong, or the card and what the agent works with.
pub fn read(text: String) -> Result(#(Card, Agent), List(Problem)) {
  use #(fields, below) <- result.try(front_matter.split(text))
  parse(fields, below)
}

/// The agent of a version that passed the check when it was published. A tool of
/// the hub may have been renamed or removed since: the agent works on without it,
/// and `read` still tells people. Any other name could give it more than it asks
/// for, or less than it needs, so it has to be known.
pub fn stored(text: String) -> Result(Agent, List(Problem)) {
  use #(fields, below) <- result.try(front_matter.split(text))
  let fields =
    list.map(fields, fn(field) {
      case field {
        #("tools", value.Sequence(items)) -> {
          let known = list.filter(items, fn(item) { !is_gone(item) })
          #("tools", value.Sequence(known))
        }
        _ -> field
      }
    })
  parse(fields, below) |> result.map(fn(found) { found.1 })
}

/// A name that only a tool of the hub can have, and none has.
fn is_gone(item: value.YamlValue) -> Bool {
  case item {
    value.String(text) -> check_tool(text) == Error(ToolUnknown(text))
    value.Null
    | value.Bool(_)
    | value.Int(_)
    | value.Float(_)
    | value.Sequence(_)
    | value.Mapping(_) -> False
  }
}

fn parse(
  fields: Fields,
  below: String,
) -> Result(#(Card, Agent), List(Problem)) {
  let instructions = string.trim(below)
  let length = string.length(instructions)
  let wrong_text = case length == 0, length > instructions_limit {
    True, _ -> [NoInstructions]
    _, True -> [InstructionsTooLong(instructions_limit)]
    _, _ -> []
  }
  let unknown =
    list.filter(fields, fn(field) {
      !list.contains(
        [
          "name", "description", "tools", "skills", "hosts", "image", "size",
          "delegation",
        ],
        field.0,
      )
    })
    |> list.map(fn(field) { FieldUnknown(field.0) })
  let card =
    front_matter.card(
      fields,
      agent: True,
      others: list.append(unknown, wrong_text),
    )
  let tools = entries(fields, "tools", check_tool)
  let skills = entries(fields, "skills", check_skill)
  let named = entries(fields, "hosts", check_host)
  let image = offer(fields, "image")
  let size = offer(fields, "size")
  let mode = delegation(fields)
  case card, tools, skills, named, image, size, mode {
    Ok(card), Ok(tools), Ok(skills), Ok(named), Ok(image), Ok(size), Ok(mode) -> {
      // Without the field the agent narrows nothing; an empty one leaves no host.
      let hosts = case list.key_find(fields, "hosts") {
        Ok(_) -> Some(named)
        Error(Nil) -> None
      }
      Ok(#(
        card,
        Agent(
          tools:,
          skills:,
          hosts:,
          image:,
          size:,
          delegation: mode,
          instructions:,
        ),
      ))
    }
    _, _, _, _, _, _, _ ->
      Error(
        list.flatten([
          problems(card),
          problems(tools),
          problems(skills),
          problems(named),
          problems(image),
          problems(size),
          problems(mode),
        ]),
      )
  }
}

fn problems(result: Result(a, List(Problem))) -> List(Problem) {
  case result {
    Ok(_) -> []
    Error(problems) -> problems
  }
}

/// The list in a field, empty when the field is not there.
fn entries(
  fields: Fields,
  field: String,
  check: fn(String) -> Result(Nil, Problem),
) -> Result(List(String), List(Problem)) {
  let invalid = Error([FieldInvalid(field)])
  case list.key_find(fields, field) {
    Error(Nil) -> Ok([])
    Ok(value.Sequence(items)) -> {
      let texts =
        list.filter_map(items, fn(item) {
          case item {
            value.String(text) -> Ok(text)
            _ -> Error(Nil)
          }
        })
      use <- bool.guard(
        when: list.length(texts) != list.length(items)
          || list.length(texts) > entries_limit
          || list.unique(texts) != texts,
        return: invalid,
      )
      let wrong =
        list.filter_map(texts, fn(text) {
          case check(text) {
            Ok(Nil) -> Error(Nil)
            Error(problem) -> Ok(problem)
          }
        })
      case wrong {
        [] -> Ok(texts)
        _ -> Error(wrong)
      }
    }
    Ok(_) -> invalid
  }
}

/// The one name in a field. Whether the operator offers it is for `check`.
fn offer(
  fields: Fields,
  field: String,
) -> Result(Option(String), List(Problem)) {
  case list.key_find(fields, field) {
    Error(Nil) -> Ok(None)
    Ok(value.String(name)) if name != "" -> Ok(Some(name))
    Ok(_) -> Error([FieldInvalid(field)])
  }
}

fn delegation(fields: Fields) -> Result(domain.Delegation, List(Problem)) {
  case list.key_find(fields, "delegation") {
    Error(Nil) | Ok(value.String("auto")) -> Ok(domain.Auto)
    Ok(value.String("disabled")) -> Ok(domain.Disabled)
    Ok(value.String("prefer")) -> Ok(domain.Prefer)
    Ok(value.String("orchestrator")) -> Ok(domain.Orchestrator)
    Ok(_) -> Error([FieldInvalid("delegation")])
  }
}

fn check_tool(text: String) -> Result(Nil, Problem) {
  let invalid = Error(FieldInvalid("tools"))
  case string.split(text, "/") {
    [name] ->
      case list.contains(hub_tools, name) {
        True -> Ok(Nil)
        False -> Error(ToolUnknown(name))
      }
    [server, tool] ->
      case
        is_made_of(server, server_characters)
        && { tool == "*" || is_made_of(tool, tool_characters) }
      {
        True -> Ok(Nil)
        False -> invalid
      }
    _ -> invalid
  }
}

fn check_host(text: String) -> Result(Nil, Problem) {
  // An agent narrows the list. The mark of a private host stays with the rule.
  case
    sandbox.host_names(text) == Ok([text])
    && !string.starts_with(text, "private:")
  {
    True -> Ok(Nil)
    False -> Error(FieldInvalid("hosts"))
  }
}

fn check_skill(text: String) -> Result(Nil, Problem) {
  let named = case string.split(text, "/") {
    ["company", name] -> Ok(#("company", name))
    ["team", "", _] | ["personal", "", _] -> Error(Nil)
    ["team", owner, name] -> Ok(#("team/" <> owner, name))
    ["personal", owner, name] -> Ok(#("personal/" <> owner, name))
    _ -> Error(Nil)
  }
  case named {
    Ok(#(scope, name)) ->
      case
        result.is_ok(domain.check_identifier(scope, "skills"))
        && front_matter.is_name(name)
      {
        True -> Ok(Nil)
        False -> Error(FieldInvalid("skills"))
      }
    Error(Nil) -> Error(FieldInvalid("skills"))
  }
}

fn is_made_of(text: String, characters: String) -> Bool {
  text != ""
  && string.length(text) <= 64
  && list.all(string.to_graphemes(text), string.contains(characters, _))
}
