//// The scheduled jobs of `cron/jobs.json` of Hermes as triggers here: what each
//// becomes, or why it cannot be one without doing something else than it did.
//// Pure.

import gleam/bool
import gleam/dynamic/decode.{type Dynamic}
import gleam/int
import gleam/json
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/platform_import/hermes_job_file.{type Found} as job_file
import triggers

pub type Job {
  Job(id: String, name: String, planned: Result(Planned, Skipped))
}

/// Why a job is left out, in words for the report.
pub type Skipped {
  Skipped(reason: String)
}

/// The text holds no list of jobs.
pub type NoList {
  NoList
}

/// What the trigger of a job holds. `notes` say what of the job is not in it.
pub type Planned {
  Planned(
    prompt: String,
    plan: triggers.Plan,
    report: triggers.Report,
    notes: List(String),
  )
}

const name_limit = 100

/// `zone` is that of the profile, for a job that names none.
pub fn read(text: String, zone zone: String) -> Result(List(Job), NoList) {
  let file = {
    use jobs <- decode.field("jobs", decode.list(decode.dynamic))
    decode.success(jobs)
  }
  use jobs <- result.map(json.parse(text, file) |> result.replace_error(NoList))
  list.index_map(jobs, fn(job, index) { one(job, index + 1, zone) })
}

fn one(job: Dynamic, number: Int, zone: String) -> Job {
  case decode.run(job, job_file.found()) {
    Error(_) -> {
      let name = "job " <> int.to_string(number)
      Job(name, name, Error(Skipped("it cannot be read")))
    }
    Ok(found) -> {
      let name = title(found)
      let id = case found.id {
        "" -> name
        id -> id
      }
      Job(id:, name:, planned: planned(found, zone))
    }
  }
}

/// One line that a trigger can have as its name.
fn title(found: Found) -> String {
  [found.name, found.prompt, "Hermes job"]
  |> list.map(fn(text) {
    // A carriage return and a line feed are one character together.
    string.replace(text, "\r\n", " ")
    |> string.replace("\r", " ")
    |> string.replace("\n", " ")
    |> string.replace("\u{0000}", "")
    |> string.slice(0, name_limit)
    |> string.trim
  })
  |> list.find(fn(text) { text != "" })
  |> result.unwrap("Hermes job")
}

fn planned(found: Found, zone: String) -> Result(Planned, Skipped) {
  use <- bool.guard(found.state == "completed", Error(Skipped("it has ended")))
  use <- bool.guard(
    found.plugin != "",
    Error(Skipped("a plugin of Hermes runs it, and plugins are not taken")),
  )
  use <- bool.guard(
    found.no_agent,
    Error(Skipped("it runs a script without a model, and scripts are not taken")),
  )
  use <- bool.guard(
    found.needs != [],
    Error(Skipped(
      "its prompt needs the output of "
      <> string.join(found.needs, " and of ")
      <> ", which is not taken",
    )),
  )
  use <- bool.guard(
    found.prompt == "" && found.skills == [],
    Error(Skipped("it has no prompt")),
  )
  use <- bool.guard(
    option.is_some(found.times) && found.kind != "once",
    Error(Skipped(
      "it runs a set number of times, which a schedule here cannot do",
    )),
  )
  let zone = case found.zone {
    "" -> zone
    own -> own
  }
  use <- bool.guard(
    string.contains(zone, "\u{0000}"),
    Error(Skipped("its time zone is not known here")),
  )
  use #(plan, time_notes) <- result.map(plan(found, zone))
  let #(prompt, skill_notes) = case found.skills {
    [] -> #(found.prompt, [])
    skills -> {
      let names = string.join(skills, ", ")
      #(string.trim(found.prompt <> "\n\nUse these skills: " <> names <> "."), [
        "it uses skills that have to be published here first: "
        <> string.inspect(names),
      ])
    }
  }
  let #(report, report_notes) = case found.deliver {
    "" | "local" -> #(triggers.kept, [])
    // As in Hermes, which keeps back a run that has nothing to tell.
    _ -> #(triggers.chat_if_news, [
      "its result goes to the chat of the person here, when it has something to report",
    ])
  }
  let unused_notes = case found.unused {
    [] -> []
    names -> [
      "these settings of it are not taken: "
      <> string.join(names, ", ")
      <> case list.contains(names, "enabled_toolsets") {
        True -> "; here it is not limited to the tools that Hermes allowed it"
        False -> ""
      },
    ]
  }
  Planned(
    prompt:,
    plan:,
    report:,
    notes: list.flatten([time_notes, unused_notes, skill_notes, report_notes]),
  )
}

fn plan(
  found: Found,
  zone: String,
) -> Result(#(triggers.Plan, List(String)), Skipped) {
  case found.kind {
    "cron" -> {
      use expression <- result.map(cron(found.expression))
      #(triggers.cron(expression, zone), [])
    }
    "interval" -> {
      // An interval has no time of day of its own. Hermes adds it to the last
      // run whatever the zone of the job is, as UTC does.
      let #(hour, minute) = utc_clock(found.anchor)
      use expression <- result.map(every(found.minutes, hour:, minute:))
      let notes = case found.minutes {
        1 -> []
        minutes -> [
          "it ran every "
          <> int.to_string(minutes)
          <> " minutes counted from its last run; here it starts at fixed times, "
          <> string.inspect(expression)
          <> " in UTC",
        ]
      }
      #(triggers.cron(expression, "UTC"), notes)
    }
    "once" ->
      timestamp.parse_rfc3339(found.run_at)
      |> result.replace_error(Skipped("its time cannot be read"))
      |> result.map(fn(at) {
        let #(seconds, _) = timestamp.to_unix_seconds_and_nanoseconds(at)
        #(triggers.once(seconds), [])
      })
    _ -> Error(Skipped("its kind of schedule is not known here"))
  }
}

/// The hour and the minute of `time` in UTC, midnight if it says none.
fn utc_clock(time: String) -> #(Int, Int) {
  case timestamp.parse_rfc3339(time) {
    Ok(at) -> {
      let #(seconds, _) = timestamp.to_unix_seconds_and_nanoseconds(at)
      #(seconds % 86_400 / 3600, seconds % 3600 / 60)
    }
    Error(Nil) -> #(0, 0)
  }
}

/// Hermes starts on either of a day of the month and a day of the week, a
/// schedule here only when both match. Names are upper case here, and Sunday
/// is only 0.
fn cron(expression: String) -> Result(String, Skipped) {
  let fields =
    string.uppercase(expression)
    |> string.replace("\t", " ")
    |> string.trim
    |> string.split(" ")
    |> list.filter(fn(field) { field != "" })
  case fields {
    [_, _, day, _, weekday] if day != "*" && weekday != "*" ->
      Error(Skipped(
        "it names a day of the month and a day of the week: Hermes starts on "
        <> "either, a schedule here only when both match",
      ))
    [minute, hour, day, month, "7"] ->
      Ok(string.join([minute, hour, day, month, "0"], " "))
    [_, _, _, _, _] -> Ok(string.join(fields, " "))
    _ -> Error(Skipped("its expression does not have five fields"))
  }
}

/// "Every N minutes" as an expression that starts at this hour and minute, where
/// the clock has one that means it.
fn every(
  minutes: Int,
  hour hour: Int,
  minute minute: Int,
) -> Result(String, Skipped) {
  let hours = minutes / 60
  case minutes {
    1 -> Ok("* * * * *")
    _ if minutes > 1 && minutes < 60 && 60 % minutes == 0 ->
      Ok(steps(minute, minutes, 60) <> " * * * *")
    _
      if minutes >= 60 && minutes <= 1440 && minutes % 60 == 0 && 24 % hours == 0
    -> Ok(int.to_string(minute) <> " " <> steps(hour, hours, 24) <> " * * *")
    _ ->
      Error(Skipped(
        "no schedule here means every " <> int.to_string(minutes) <> " minutes",
      ))
  }
}

/// The field of the times below `end` that are `step` apart, `one` among them.
fn steps(one: Int, step: Int, end: Int) -> String {
  let first = one % step
  case first {
    _ if step == end -> int.to_string(first)
    0 if step == 1 -> "*"
    0 -> "*/" <> int.to_string(step)
    _ ->
      list.repeat(Nil, end / step)
      |> list.index_map(fn(_, index) { int.to_string(first + index * step) })
      |> string.join(",")
  }
}
