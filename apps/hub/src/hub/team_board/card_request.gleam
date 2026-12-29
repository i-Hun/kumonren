//// The body of a request that adds one card or a plan of cards.

import gleam/dynamic/decode
import gleam/option.{type Option, None}
import hub/team_board/plan_body
import hub/team_board/result_check.{type Check}
import task_goals

pub type New {
  New(
    title: String,
    body: String,
    assignee: Option(String),
    waits_for: List(String),
    plan: Option(Option(task_goals.Goal)),
    model: Option(String),
    priority: Option(String),
    start_at: Option(Int),
    /// Who checks the result; none for what the autonomy level says.
    check: Option(Check),
  )
}

pub fn card() -> decode.Decoder(New) {
  use title <- decode.field("title", decode.string)
  use body <- decode.optional_field("body", "", decode.string)
  use assignee <- decode.optional_field(
    "assignee",
    None,
    decode.optional(decode.string),
  )
  use waits_for <- decode.optional_field(
    "waits_for",
    [],
    decode.list(decode.string),
  )
  use plan <- plan_body.field()
  use model <- decode.optional_field(
    "model",
    None,
    decode.optional(decode.string),
  )
  use priority <- decode.optional_field(
    "priority",
    None,
    decode.optional(decode.string),
  )
  use start_at <- decode.optional_field(
    "start_at",
    None,
    decode.optional(decode.int),
  )
  use check <- result_check.field()
  decode.success(New(
    check:,
    start_at:,
    title:,
    body:,
    assignee:,
    waits_for:,
    plan:,
    model:,
    priority:,
  ))
}

pub fn plan() -> decode.Decoder(#(Option(String), List(New))) {
  use model <- decode.optional_field(
    "model",
    None,
    decode.optional(decode.string),
  )
  use cards <- decode.field("cards", decode.list(card()))
  decode.success(#(model, cards))
}
