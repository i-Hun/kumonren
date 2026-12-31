//// What may be told of how a sandbox runs or ended, as JSON: the launcher
//// writes it and the hub reads it with this one module, so no word of a program
//// travels in it. The words are those of `sandbox/words`.

import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/option.{type Option}
import sandbox/domain
import sandbox/words

/// `recorded` is false where the driver keeps no such evidence. A missing
/// `current` or `previous` means that there is none, not that all was well.
pub type Report {
  Report(
    state: domain.State,
    recorded: Bool,
    current: Option(words.Instance),
    previous: Option(words.Instance),
  )
}

pub fn to_json(report: Report) -> Json {
  json.object([
    #("state", json.string(state_word(report.state))),
    #("recorded", json.bool(report.recorded)),
    #("current", json.nullable(report.current, instance_json)),
    #("previous", json.nullable(report.previous, instance_json)),
  ])
}

fn state_word(state: domain.State) -> String {
  case state {
    domain.Absent -> "absent"
    domain.Running -> "running"
    domain.Changing -> "changing"
    domain.Stopped -> "stopped"
    domain.Broken -> "broken"
  }
}

fn instance_json(instance: words.Instance) -> Json {
  json.object([
    #("phase", json.string(words.phase_word(instance.phase))),
    #("reason", reason_json(instance.reason)),
    #("restarts", json.nullable(instance.restarts, json.int)),
    #("container", container_json(instance.container)),
    #("last_end", json.nullable(instance.last_end, end_json)),
  ])
}

fn reason_json(reason: Option(words.Reason)) -> Json {
  json.nullable(reason, fn(reason) { json.string(words.reason_word(reason)) })
}

fn time_json(time: Option(words.Time)) -> Json {
  json.nullable(time, fn(time) { json.string(words.time_text(time)) })
}

fn container_json(container: words.Container) -> Json {
  let tagged = fn(state, fields) {
    json.object([#("state", json.string(state)), ..fields])
  }
  case container {
    words.Unreported -> tagged("unreported", [])
    words.Waiting(reason) ->
      tagged("waiting", [#("reason", reason_json(reason))])
    words.Alive(started_at) ->
      tagged("running", [#("started_at", time_json(started_at))])
    words.Ended(end) -> tagged("ended", [#("end", end_json(end))])
  }
}

fn end_json(end: words.End) -> Json {
  json.object([
    #("reason", reason_json(end.reason)),
    #("exit_code", json.nullable(end.exit_code, json.int)),
    #("signal", json.nullable(end.signal, json.int)),
    #("finished_at", time_json(end.finished_at)),
  ])
}

/// Reads what `to_json` writes. Only these fields are taken; an unknown word
/// becomes `Unknown` or `Other`, and an unknown state is no report at all.
pub fn decoder() -> Decoder(Report) {
  use state <- decode.field("state", state_decoder())
  use recorded <- decode.field("recorded", decode.bool)
  use current <- decode.field("current", decode.optional(instance_decoder()))
  use previous <- decode.field("previous", decode.optional(instance_decoder()))
  decode.success(Report(state:, recorded:, current:, previous:))
}

fn state_decoder() -> Decoder(domain.State) {
  use word <- decode.then(decode.string)
  case word {
    "absent" -> decode.success(domain.Absent)
    "running" -> decode.success(domain.Running)
    "changing" -> decode.success(domain.Changing)
    "stopped" -> decode.success(domain.Stopped)
    "broken" -> decode.success(domain.Broken)
    _ -> decode.failure(domain.Absent, "a state")
  }
}

fn instance_decoder() -> Decoder(words.Instance) {
  use word <- decode.field("phase", decode.string)
  use reason <- decode.field("reason", reason_decoder())
  use restarts <- decode.field("restarts", decode.optional(decode.int))
  use container <- decode.field("container", container_decoder())
  use last_end <- decode.field("last_end", decode.optional(end_decoder()))
  decode.success(words.Instance(
    phase: words.phase(word),
    reason:,
    restarts:,
    container:,
    last_end:,
  ))
}

fn reason_decoder() -> Decoder(Option(words.Reason)) {
  decode.optional(decode.map(decode.string, words.reason))
}

fn time_decoder() -> Decoder(Option(words.Time)) {
  decode.map(decode.optional(decode.string), fn(text) {
    option.then(text, words.time)
  })
}

fn container_decoder() -> Decoder(words.Container) {
  use state <- decode.field("state", decode.string)
  case state {
    "waiting" -> {
      use reason <- decode.field("reason", reason_decoder())
      decode.success(words.Waiting(reason))
    }
    "running" -> {
      use started_at <- decode.field("started_at", time_decoder())
      decode.success(words.Alive(started_at))
    }
    "ended" -> {
      use end <- decode.field("end", end_decoder())
      decode.success(words.Ended(end))
    }
    "unreported" -> decode.success(words.Unreported)
    _ -> decode.failure(words.Unreported, "a state of a container")
  }
}

fn end_decoder() -> Decoder(words.End) {
  use reason <- decode.field("reason", reason_decoder())
  use exit_code <- decode.field("exit_code", decode.optional(decode.int))
  use signal <- decode.field("signal", decode.optional(decode.int))
  use finished_at <- decode.field("finished_at", time_decoder())
  decode.success(words.End(reason:, exit_code:, signal:, finished_at:))
}
