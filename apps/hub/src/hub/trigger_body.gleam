//// Request and response bodies for trigger definitions.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/key_answers
import manual_schedules
import triggers

pub type Body {
  Body(
    name: String,
    prompt: String,
    team: Option(String),
    conversation: Option(String),
    script: Option(String),
    at: Option(String),
    cron: Option(String),
    zone: Option(String),
    event: Option(Event),
    /// `kept`, `chat` or `chat_if_news`.
    report: String,
    /// The id of a thread destination of the team.
    destination: Option(String),
  )
}

pub fn decoder() -> Decoder(Body) {
  let optional = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  use name <- decode.field("name", decode.string)
  use prompt <- decode.field("prompt", decode.string)
  use team <- optional("team")
  use conversation <- optional("conversation")
  use script <- optional("script")
  use at <- optional("at")
  use cron <- optional("cron")
  use zone <- optional("zone")
  use event <- decode.optional_field(
    "event",
    None,
    decode.optional(event_decoder()),
  )
  use report <- decode.optional_field("report", "kept", decode.string)
  use destination <- optional("destination")
  decode.success(Body(
    name:,
    prompt:,
    team:,
    conversation:,
    script:,
    at:,
    cron:,
    zone:,
    event:,
    report:,
    destination:,
  ))
}

pub fn pause_decoder() -> Decoder(#(Bool, Option(Int))) {
  use paused <- decode.field("paused", decode.bool)
  use version <- decode.optional_field(
    "definition_version",
    None,
    decode.map(decode.int, Some),
  )
  decode.success(#(paused, version))
}

pub fn view(trigger: triggers.Trigger) -> Json {
  let plan = case triggers.expression(trigger.plan) {
    Some(#(cron, zone)) -> [
      #("cron", json.string(cron)),
      #("zone", json.string(zone)),
    ]
    None -> []
  }
  let event = case triggers.checked_by(trigger.plan) {
    Some(#(check, header)) -> [
      #(
        "event",
        json.object([
          #("check", json.string(check)),
          #("header", json.string(header)),
          #("path", json.string("/hooks/" <> trigger.id)),
          ..only_view(trigger.plan)
        ]),
      ),
    ]
    None -> []
  }
  let fields = case trigger.definition_version {
    None -> event
    Some(version) -> [#("definition_version", json.int(version)), ..event]
  }
  let fields = case trigger.loop_status {
    None -> fields
    Some(status) -> [#("loop", json.string(status)), ..fields]
  }
  json.object([
    #("id", json.string(trigger.id)),
    #("name", json.string(trigger.name)),
    #("prompt", json.string(trigger.prompt)),
    #("team", json.nullable(trigger.team, json.string)),
    #("conversation", json.nullable(trigger.conversation, json.string)),
    #("next_at", json.nullable(trigger.next_at, key_answers.time)),
    #("paused", json.bool(trigger.paused)),
    #("can_run_now", json.bool(manual_schedules.available(trigger))),
    #("script", json.nullable(trigger.script, json.string)),
    #("report", json.string(triggers.report_name(trigger.report))),
    #("destination", json.nullable(trigger.destination, json.string)),
    ..list.append(plan, fields)
  ])
}

fn only_view(plan: triggers.Plan) -> List(#(String, Json)) {
  case triggers.narrowed_to(plan) {
    Some(#(field, values)) -> [
      #(
        "only",
        json.object([
          #("field", json.string(field)),
          #("values", json.array(values, json.string)),
        ]),
      ),
    ]
    None -> []
  }
}

/// The code of why the body names no time.
pub type NoPlan {
  NoPlan(code: String)
}

fn event_decoder() -> Decoder(Event) {
  use check <- decode.field("check", decode.string)
  use header <- decode.optional_field("header", "", decode.string)
  use only <- decode.optional_field(
    "only",
    None,
    decode.optional(only_decoder()),
  )
  decode.success(Event(check:, header: string.lowercase(header), only:))
}

fn only_decoder() -> Decoder(triggers.Only) {
  use field <- decode.field("field", decode.string)
  use values <- decode.field("values", decode.list(decode.string))
  decode.success(triggers.only(field, values))
}

/// What the body says about the events of another program.
pub type Event {
  Event(check: String, header: String, only: Option(triggers.Only))
}

/// One time, an expression with its zone, or events.
pub fn plan(
  at: Option(String),
  cron: Option(String),
  zone: Option(String),
  event: Option(Event),
) -> Result(triggers.Plan, NoPlan) {
  case event {
    Some(event) -> event_plan(event, at, cron, zone)
    None -> time_plan(at, cron, zone)
  }
}

/// Events come without a time.
fn event_plan(
  event: Event,
  at: Option(String),
  cron: Option(String),
  zone: Option(String),
) -> Result(triggers.Plan, NoPlan) {
  use <- bool.guard(
    option.is_some(at) || option.is_some(cron) || option.is_some(zone),
    Error(NoPlan("invalid_event")),
  )
  use check <- result.map(case event.check, event.header {
    "standard", "" -> Ok(triggers.standard)
    "signed", header -> Ok(triggers.signed(header))
    "token", header -> Ok(triggers.token(header))
    _, _ -> Error(NoPlan("invalid_event"))
  })
  triggers.event(check, event.only)
}

fn time_plan(
  at: Option(String),
  cron: Option(String),
  zone: Option(String),
) -> Result(triggers.Plan, NoPlan) {
  case at, cron, zone {
    Some(at), None, None ->
      timestamp.parse_rfc3339(at)
      |> result.map(fn(at) {
        let #(seconds, _) = timestamp.to_unix_seconds_and_nanoseconds(at)
        triggers.once(seconds)
      })
      |> result.replace_error(NoPlan("invalid_time"))
    None, Some(expression), Some(zone) -> Ok(triggers.cron(expression, zone))
    None, Some(_), None -> Error(NoPlan("unknown_zone"))
    _, _, _ -> Error(NoPlan("invalid_time"))
  }
}
