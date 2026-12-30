//// The schedule tool's ordinary and bounded add arguments.

import gleam/bool
import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/option.{type Option, None, Some}
import gleam/result
import trigger_loops

pub type Wanted {
  Wanted(
    action: String,
    id: Option(String),
    name: Option(String),
    prompt: Option(String),
    timing: Timing,
  )
}

pub type Timing {
  Timed(Ordinary)
  Loop(Result(trigger_loops.Settings, InvalidLoop))
}

pub type Ordinary {
  Ordinary(
    at: Option(String),
    cron: Option(String),
    zone: Option(String),
    here: Option(Bool),
    script: Option(String),
    report: Option(String),
  )
}

pub type InvalidLoop {
  InvalidLoop
}

pub fn decoder() -> decode.Decoder(Wanted) {
  use action <- decode.field("action", decode.string)
  use id <- text("id")
  use name <- text("name")
  use prompt <- text("prompt")
  use loop <- decode.optional_field(
    "loop",
    None,
    decode.map(decode.dynamic, Some),
  )
  use timing <- decode.then(case loop {
    None -> timed()
    Some(raw) -> {
      use allowed <- compatible
      decode.success(
        Loop(case allowed {
          True -> loop_settings(raw)
          False -> Error(InvalidLoop)
        }),
      )
    }
  })
  decode.success(Wanted(action:, id:, name:, prompt:, timing:))
}

fn text(
  field: String,
  next: fn(Option(String)) -> decode.Decoder(a),
) -> decode.Decoder(a) {
  decode.optional_field(field, None, decode.optional(decode.string), next)
}

fn timed() -> decode.Decoder(Timing) {
  use at <- text("at")
  use cron <- text("cron")
  use zone <- text("zone")
  use here <- decode.optional_field("here", None, decode.optional(decode.bool))
  use script <- text("script")
  use report <- text("report")
  decode.success(Timed(Ordinary(at:, cron:, zone:, here:, script:, report:)))
}

fn compatible(next: fn(Bool) -> decode.Decoder(a)) -> decode.Decoder(a) {
  let present = fn(field, next) {
    decode.optional_field(
      field,
      False,
      decode.map(decode.dynamic, fn(_) { True }),
      next,
    )
  }
  use at <- present("at")
  use cron <- present("cron")
  use zone <- present("zone")
  use script <- present("script")
  use report <- present("report")
  use here <- decode.optional_field(
    "here",
    True,
    decode.map(decode.dynamic, fn(value) {
      decode.run(value, decode.bool) == Ok(True)
    }),
  )
  next(here && !{ at || cron || zone || script || report })
}

fn loop_settings(raw: Dynamic) -> Result(trigger_loops.Settings, InvalidLoop) {
  use fields <- result.try(
    decode.run(raw, decode.dict(decode.string, decode.dynamic))
    |> result.replace_error(InvalidLoop),
  )
  let known =
    dict.fold(fields, True, fn(known, field, _) {
      known
      && case field {
        "max_ticks"
        | "spend_micro"
        | "interval_seconds"
        | "min_seconds"
        | "max_seconds"
        | "stop_condition" -> True
        _ -> False
      }
    })
  use <- bool.guard(!known, Error(InvalidLoop))
  decode.run(raw, settings())
  |> result.replace_error(InvalidLoop)
  |> result.flatten
}

fn settings() -> decode.Decoder(Result(trigger_loops.Settings, InvalidLoop)) {
  let seconds = fn(field, next) {
    decode.optional_field(field, None, decode.map(decode.int, Some), next)
  }
  use max_ticks <- decode.field("max_ticks", decode.int)
  use spend_micro <- decode.field("spend_micro", decode.int)
  use interval <- seconds("interval_seconds")
  use minimum <- seconds("min_seconds")
  use maximum <- seconds("max_seconds")
  use stop_condition <- decode.optional_field(
    "stop_condition",
    None,
    decode.map(decode.string, Some),
  )
  decode.success(case interval, minimum, maximum {
    Some(fixed), None, None ->
      Ok(trigger_loops.Settings(
        max_ticks:,
        spend_micro:,
        min_seconds: fixed,
        max_seconds: fixed,
        stop_condition:,
      ))
    None, Some(min_seconds), Some(max_seconds) ->
      Ok(trigger_loops.Settings(
        max_ticks:,
        spend_micro:,
        min_seconds:,
        max_seconds:,
        stop_condition:,
      ))
    _, _, _ -> Error(InvalidLoop)
  })
}
