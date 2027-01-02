//// What a call of the agent's `tasks` tool asks for.

import gleam/dynamic/decode
import gleam/option.{type Option, None, Some}
import hub/personal_plan as plan

pub type Card {
  Card(title: String, body: String)
}

pub type Wanted {
  Wanted(
    action: String,
    task: Option(String),
    card: Card,
    part_of: Option(String),
    assignee: Option(String),
    waits_for: List(String),
    model: Option(Option(String)),
    revision: Option(Int),
    cards: List(plan.Item),
    priority: Option(String),
    file: Option(String),
    project: Option(String),
    replacement: Option(String),
    /// The card of the agent works until this command passes.
    check_command: Option(String),
    /// The card of the agent works until this holds.
    done_when: Option(String),
  )
}

pub fn decoder() -> decode.Decoder(Wanted) {
  let text = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  use action <- decode.field("action", decode.string)
  use task <- text("task")
  use title <- text("title")
  use body <- text("body")
  use part_of <- text("part_of")
  use assignee <- text("assignee")
  use priority <- text("priority")
  use file <- text("file")
  use waits_for <- decode.optional_field(
    "waits_for",
    [],
    decode.list(decode.string),
  )
  // Only an explicit null clears a choice. An omitted field is not an edit.
  use model <- decode.optional_field(
    "model",
    None,
    decode.map(decode.optional(decode.string), Some),
  )
  use revision <- decode.optional_field(
    "revision",
    None,
    decode.map(decode.int, Some),
  )
  use cards <- decode.optional_field("cards", [], decode.list(plan.item()))
  use project <- text("project")
  use replacement <- text("replacement")
  use check_command <- text("check_command")
  use done_when <- text("done_when")
  let card = Card(option.unwrap(title, ""), option.unwrap(body, ""))
  decode.success(Wanted(
    action:,
    task:,
    card:,
    part_of:,
    assignee:,
    waits_for:,
    model:,
    revision:,
    cards:,
    priority:,
    file:,
    project:,
    replacement:,
    check_command:,
    done_when:,
  ))
}
