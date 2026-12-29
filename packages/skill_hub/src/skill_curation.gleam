//// A public file of the skill_hub module: the rules of the curator of skills
//// that need no database. Settings with their bounds and what a run
//// reports.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Settings {
  Settings(
    curation: Bool,
    merging: Bool,
    rebuild: Bool,
    limit_bytes: Int,
    target_bytes: Int,
    every_hours: Int,
    stale_days: Int,
    archive_days: Int,
    /// Empty is the model of the installation.
    model: String,
  )
}

/// What one owner has set.
pub type Overrides {
  Overrides(
    curation: Option(Bool),
    merging: Option(Bool),
    rebuild: Option(Bool),
    limit_bytes: Option(Int),
    target_bytes: Option(Int),
    every_hours: Option(Int),
    stale_days: Option(Int),
    archive_days: Option(Int),
    model: Option(String),
  )
}

pub const unset = Overrides(None, None, None, None, None, None, None, None, None)

const built_in = Settings(True, True, True, 20_000, 18_000, 24, 30, 90, "")

/// An own number wins over that of the installation. A switch that the
/// installation turned off stays off. The pairs are kept in order.
pub fn effective(installation: Overrides, own: Overrides) -> Settings {
  let switch = fn(installed: Option(Bool), owned: Option(Bool)) {
    case installed {
      Some(False) -> False
      _ -> option.unwrap(option.or(owned, installed), True)
    }
  }
  let limit =
    pick(own.limit_bytes, installation.limit_bytes, built_in.limit_bytes)
  let target =
    pick(own.target_bytes, installation.target_bytes, built_in.target_bytes)
  let stale = pick(own.stale_days, installation.stale_days, built_in.stale_days)
  let archive =
    pick(own.archive_days, installation.archive_days, built_in.archive_days)
  let archive = int.max(archive, 2)
  Settings(
    curation: switch(installation.curation, own.curation),
    merging: switch(installation.merging, own.merging),
    rebuild: switch(installation.rebuild, own.rebuild),
    limit_bytes: limit,
    target_bytes: int.min(target, limit * 9 / 10),
    every_hours: interval(installation.every_hours, own.every_hours),
    stale_days: int.min(stale, archive - 1),
    archive_days: archive,
    model: option.unwrap(
      option.or(own.model, installation.model),
      built_in.model,
    ),
  )
}

/// Hours between curator passes. The owner's interval takes precedence.
pub fn interval(installation: Option(Int), own: Option(Int)) -> Int {
  pick(own, installation, built_in.every_hours)
}

fn pick(owned: Option(a), installed: Option(a), fallback: a) -> a {
  option.unwrap(option.or(owned, installed), fallback)
}

/// The name of a setting that is not within its bounds.
pub type OutOfBounds {
  OutOfBounds(field: String)
}

/// The first field that is outside its bounds.
pub fn check(wanted: Overrides) -> Result(Nil, OutOfBounds) {
  let within = fn(value: Option(Int), low, high, field) {
    case value {
      Some(value) if value < low || value > high -> Error(OutOfBounds(field))
      _ -> Ok(Nil)
    }
  }
  use Nil <- result.try(within(wanted.limit_bytes, 4000, 200_000, "limit_bytes"))
  let limit = option.unwrap(wanted.limit_bytes, 200_000)
  use Nil <- result.try(within(
    wanted.target_bytes,
    2000,
    limit * 9 / 10,
    "target_bytes",
  ))
  use Nil <- result.try(within(wanted.every_hours, 1, 720, "every_hours"))
  use Nil <- result.try(within(wanted.stale_days, 1, 3650, "stale_days"))
  use Nil <- result.try(within(wanted.archive_days, 2, 3650, "archive_days"))
  case wanted.stale_days, wanted.archive_days {
    Some(stale), Some(archive) ->
      bool.guard(archive <= stale, Error(OutOfBounds("archive_days")), fn() {
        Ok(Nil)
      })
    _, _ -> Ok(Nil)
  }
}

/// Why the answer of a model was not taken.
pub type Rejection {
  Rejection(reason: String)
}

/// A line that now says something else, and what says it.
pub type Merged {
  Merged(old: String, new: String)
}

/// A line that is gone, why, and the words that show it.
pub type Removed {
  Removed(line: String, reason: String, evidence: String)
}

pub type Report {
  Report(
    moved: List(String),
    merged: List(Merged),
    removed: List(Removed),
    unchecked: List(String),
    /// Names of skills that nobody used for a while.
    stale: List(String),
    error: Option(String),
  )
}

pub const empty_report = Report([], [], [], [], [], None)

/// What a run did to one skill: the version in use before and after, and
/// whether it archived it.
pub type Change {
  Change(skill: String, before: Option(Int), after: Option(Int), archived: Bool)
}

pub fn report_json(report: Report) -> Json {
  let texts = fn(found) { json.array(found, json.string) }
  json.object([
    #("moved", texts(report.moved)),
    #(
      "merged",
      json.array(report.merged, fn(one) {
        json.object([
          #("old", json.string(one.old)),
          #("new", json.string(one.new)),
        ])
      }),
    ),
    #(
      "removed",
      json.array(report.removed, fn(one) {
        json.object([
          #("line", json.string(one.line)),
          #("reason", json.string(one.reason)),
          #("evidence", json.string(one.evidence)),
        ])
      }),
    ),
    #("unchecked", texts(report.unchecked)),
    #("stale", texts(report.stale)),
    #("error", json.nullable(report.error, json.string)),
  ])
}

pub fn merged_decoder() -> Decoder(Merged) {
  use old <- decode.field("old", decode.string)
  use new <- decode.field("new", decode.string)
  decode.success(Merged(old:, new:))
}

pub fn removed_decoder() -> Decoder(Removed) {
  use line <- decode.field("line", decode.string)
  use reason <- decode.optional_field("reason", "", decode.string)
  use evidence <- decode.optional_field("evidence", "", decode.string)
  decode.success(Removed(line:, reason:, evidence:))
}

fn report_decoder() -> Decoder(Report) {
  let texts = decode.list(decode.string)
  use moved <- decode.field("moved", texts)
  use merged <- decode.field("merged", decode.list(merged_decoder()))
  use removed <- decode.field("removed", decode.list(removed_decoder()))
  use unchecked <- decode.field("unchecked", texts)
  use stale <- decode.field("stale", texts)
  use error <- decode.field("error", decode.optional(decode.string))
  decode.success(Report(moved:, merged:, removed:, unchecked:, stale:, error:))
}

/// The owner of the settings of a scope: `person/<id>` for a personal one.
pub fn owner_of(scope: String) -> String {
  case string.split_once(scope, "personal/") {
    Ok(#("", person)) -> "person/" <> person
    _ -> scope
  }
}

pub fn parse_report(text: String) -> Result(Report, json.DecodeError) {
  json.parse(text, report_decoder())
}

pub fn changes_json(changes: List(Change)) -> Json {
  json.preprocessed_array(
    list.map(changes, fn(change) {
      json.object([
        #("skill", json.string(change.skill)),
        #("before", json.nullable(change.before, json.int)),
        #("after", json.nullable(change.after, json.int)),
        #("archived", json.bool(change.archived)),
      ])
    }),
  )
}

pub fn parse_changes(text: String) -> Result(List(Change), json.DecodeError) {
  let change = {
    use skill <- decode.field("skill", decode.string)
    use before <- decode.field("before", decode.optional(decode.int))
    use after <- decode.field("after", decode.optional(decode.int))
    use archived <- decode.field("archived", decode.bool)
    decode.success(Change(skill:, before:, after:, archived:))
  }
  json.parse(text, decode.list(change))
}
