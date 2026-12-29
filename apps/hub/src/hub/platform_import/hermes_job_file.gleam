//// One job of `cron/jobs.json` of Hermes as the file writes it. Pure.

import gleam/dynamic/decode.{type Decoder}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// One job as the file has it, with "" and nought for what it does not say.
pub type Found {
  Found(
    id: String,
    name: String,
    prompt: String,
    skills: List(String),
    kind: String,
    expression: String,
    minutes: Int,
    run_at: String,
    zone: String,
    state: String,
    times: Option(Int),
    deliver: String,
    no_agent: Bool,
    needs: List(String),
    plugin: String,
    /// The first time that says when an interval counts from.
    anchor: String,
    /// The names of what is set for the job and has no place in a trigger.
    unused: List(String),
  )
}

/// Settings of a job of Hermes that a trigger does not have.
const without_place = [
  "workdir", "enabled_toolsets", "model", "provider", "base_url",
  "reasoning_effort", "failure_deliver", "attach_to_session", "wrap_response",
  "grace_minutes", "catch_up", "jitter_seconds",
]

pub fn found() -> Decoder(Found) {
  use id <- text("id")
  use name <- text("name")
  use prompt <- text("prompt")
  use skills <- maybe("skills", decode.list(decode.string))
  use skill <- text("skill")
  use schedule <- decode.field("schedule", schedule())
  let #(kind, expression, minutes, run_at) = schedule
  use zone <- text("timezone")
  use state <- text("state")
  use times <- maybe(
    "repeat",
    decode.optionally_at(["times"], None, decode.optional(decode.int)),
  )
  use deliver <- text("deliver")
  use no_agent <- maybe("no_agent", decode.bool)
  use script <- text("script")
  use monitor_script <- text("monitor_script")
  use monitor_url <- text("monitor_url")
  use context_from <- maybe("context_from", decode.dynamic)
  use plugin <- text("owner_plugin")
  use next_run <- text("next_run_at")
  use last_run <- text("last_run_at")
  use created <- text("created_at")
  use unused <- set_of(without_place)
  let anchor =
    list.find([next_run, last_run, created], fn(time) { time != "" })
    |> result.unwrap("")
  let skills = case option.unwrap(skills, []), skill {
    [], "" -> []
    [], skill -> [skill]
    skills, _ -> skills
  }
  let needs =
    [
      #("a script", script != ""),
      #("a monitor", monitor_script != "" || monitor_url != ""),
      #("another job", option.is_some(context_from)),
    ]
    |> list.filter(fn(need) { need.1 })
    |> list.map(fn(need) { need.0 })
  decode.success(Found(
    id:,
    name:,
    prompt: string.trim(prompt),
    skills:,
    kind:,
    expression:,
    minutes:,
    run_at:,
    zone:,
    state:,
    // Nought or less is "forever" in Hermes.
    times: option.flatten(times) |> option.then(positive),
    deliver:,
    no_agent: option.unwrap(no_agent, False),
    needs:,
    plugin:,
    anchor:,
    unused:,
  ))
}

fn positive(times: Int) -> Option(Int) {
  case times > 0 {
    True -> Some(times)
    False -> None
  }
}

/// Those of `names` that the job sets to something.
fn set_of(
  names: List(String),
  next: fn(List(String)) -> Decoder(a),
) -> Decoder(a) {
  case names {
    [] -> next([])
    [name, ..rest] -> {
      use value <- maybe(name, decode.dynamic)
      use found <- set_of(rest)
      let set = case value {
        Some(value) -> decode.run(value, decode.string) != Ok("")
        None -> False
      }
      next(case set {
        True -> [name, ..found]
        False -> found
      })
    }
  }
}

fn schedule() -> Decoder(#(String, String, Int, String)) {
  use kind <- text("kind")
  use expression <- text("expr")
  use minutes <- maybe("minutes", decode.int)
  use run_at <- text("run_at")
  decode.success(#(kind, expression, option.unwrap(minutes, 0), run_at))
}

/// A field that may be missing or null.
fn maybe(
  name: String,
  value: Decoder(value),
  next: fn(Option(value)) -> Decoder(a),
) -> Decoder(a) {
  decode.optional_field(name, None, decode.optional(value), next)
}

fn text(name: String, next: fn(String) -> Decoder(a)) -> Decoder(a) {
  use value <- maybe(name, decode.string)
  next(option.unwrap(value, ""))
}
