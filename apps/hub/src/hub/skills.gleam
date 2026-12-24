//// What a person does with a skill, for every surface of the hub. `rights`
//// says whether they may and `skill_hub` does it, or the registry for the
//// label and the history of a skill.
////
//// The label `production` says which version is in use. Publishing moves it to
//// the new version, and moving it back is the rollback.

import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/result
import hub/context.{type Context}
import registry
import rights
import skill_hub

pub const in_use = "production"

/// Where a skill is: its owner and its name.
pub type Address {
  Address(scope: String, name: String)
}

/// Why something was not shown or a step not taken.
pub type Stop {
  Rights(rights.Refusal)
  Skill(skill_hub.Refusal)
  /// The version was published, and then could not be put to use.
  NotPutToUse(Stop)
}

pub fn history(ctx: Context, skill: Address) -> Result(registry.History, Stop) {
  registry.read_history(
    registry.postgres(ctx.db),
    scopes: [skill.scope],
    record: registry.Record(skill.scope, registry.Skill, skill.name),
  )
  |> in_registry
}

/// The number of the last move of the label, 0 when it never moved.
pub fn moves(history: registry.History) -> Int {
  list.fold(history.moves, 0, fn(last, move) {
    case move.label == in_use {
      True -> int.max(last, move.number)
      False -> last
    }
  })
}

pub fn current(history: registry.History) -> Option(Int) {
  let last = moves(history)
  history.moves
  |> list.find(fn(move) { move.label == in_use && move.number == last })
  |> result.map(fn(move) { move.version })
  |> option.from_result
}

pub fn save(
  ctx: Context,
  person: String,
  skill: Address,
  version: Int,
  files: List(skill_hub.File),
  seen: Option(String),
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(may(ctx, person, rights.Write, skill.scope))
  skill_hub.save_draft(
    skill_hub.postgres(ctx.db),
    scopes: [skill.scope],
    scope: skill.scope,
    name: skill.name,
    version:,
    files:,
    seen:,
    person:,
  )
  |> result.map_error(Skill)
}

pub fn change(
  ctx: Context,
  person: String,
  skill: Address,
  version: Int,
  sha256: String,
  step: registry.Step,
) -> Result(registry.Outcome, Stop) {
  let action = case step {
    registry.Submit -> rights.Write
    registry.Publish | registry.Reject -> rights.Publish
  }
  use Nil <- result.try(may(ctx, person, action, skill.scope))
  skill_hub.change_state(
    skill_hub.postgres(ctx.db),
    scopes: [skill.scope],
    scope: skill.scope,
    name: skill.name,
    version:,
    sha256:,
    step:,
    person:,
  )
  |> result.map_error(Skill)
}

/// Two writes: when the second fails, the version is published and its page
/// offers to use it.
pub fn publish(
  ctx: Context,
  person: String,
  skill: Address,
  version: Int,
  sha256: String,
  seen: Int,
) -> Result(registry.Outcome, Stop) {
  use _ <- result.try(change(
    ctx,
    person,
    skill,
    version,
    sha256,
    registry.Publish,
  ))
  put_to_use(ctx, person, skill, version, seen)
  |> result.map_error(NotPutToUse)
}

pub fn put_to_use(
  ctx: Context,
  person: String,
  skill: Address,
  version: Int,
  seen: Int,
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(may(ctx, person, rights.Publish, skill.scope))
  registry.move_label(
    registry.postgres(ctx.db),
    scopes: [skill.scope],
    record: registry.Record(skill.scope, registry.Skill, skill.name),
    label: in_use,
    version:,
    seen:,
    person:,
  )
  |> in_registry
}

pub fn may(
  ctx: Context,
  person: String,
  action: rights.Action,
  scope: String,
) -> Result(Nil, Stop) {
  rights.check(rights.postgres(ctx.db), person:, action:, scope:)
  |> result.map_error(Rights)
}

pub fn scopes(
  ctx: Context,
  person: String,
  action: rights.Action,
) -> Result(List(String), Stop) {
  rights.scopes(rights.postgres(ctx.db), person:, action:)
  |> result.map_error(Rights)
}

pub fn in_registry(result: Result(a, registry.Refusal)) -> Result(a, Stop) {
  result.map_error(result, fn(refusal) { Skill(skill_hub.Refused(refusal)) })
}
