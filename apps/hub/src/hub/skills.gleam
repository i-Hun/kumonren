//// What a person does with a skill, for every surface of the hub. `rights`
//// says whether they may and `skill_hub` does it, or the registry for the
//// label and the history of a skill.
////
//// The label `production` says which version is in use. A publisher moves it
//// to a published version, and moving it back is the rollback.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/launcher_setting
import registry
import rights
import skill_hub

/// The label of the version that agents get.
pub const in_use = "production"

/// Where a skill is: its owner and its name.
pub type Address {
  Address(scope: String, name: String)
}

/// Why something was not shown or a step not taken.
pub type Stop {
  Rights(rights.Refusal)
  Skill(skill_hub.Refusal)
}

/// Checks no right: the caller has to ask `may` for `Write` first.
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

/// The version in use, `None` when the label never moved.
pub fn current(history: registry.History) -> Option(Int) {
  let last = moves(history)
  history.moves
  |> list.find(fn(move) { move.label == in_use && move.number == last })
  |> result.map(fn(move) { move.version })
  |> option.from_result
}

/// The store of the Skill Hub, with what an agent can ask for here.
pub fn store(ctx: Context) -> skill_hub.Store {
  let offered = case ctx.sandbox {
    Some(sandbox) -> sandbox.offered
    None -> launcher_setting.nothing()
  }
  skill_hub.postgres(ctx.db)
  |> skill_hub.offering(#(offered.images, offered.sizes))
}

/// For whoever writes in the scope. Unfinished files are saved too.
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
    store(ctx),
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

/// Submitting needs the right to write, publishing and rejecting the right to
/// publish.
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
    store(ctx),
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

/// Moves the label for whoever may publish. An older version is a rollback.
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

/// With whom the skill was shared and when, for whoever writes in its scope.
pub fn access(
  ctx: Context,
  person: String,
  skill: Address,
) -> Result(List(skill_hub.AccessChange), Stop) {
  use Nil <- result.try(may(ctx, person, rights.Write, skill.scope))
  skill_hub.list_access(
    store(ctx),
    scopes: [skill.scope],
    scope: skill.scope,
    name: skill.name,
  )
  |> result.map_error(Skill)
}

/// Lets the scope `with` use the skill, or takes that back. Whether there is
/// such a scope is not asked: the answer would show hidden teams.
pub fn share(
  ctx: Context,
  person: String,
  skill: Address,
  with: String,
  grant: skill_hub.Grant,
  seen: Int,
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(may(ctx, person, rights.Publish, skill.scope))
  skill_hub.change_access(
    store(ctx),
    scopes: [skill.scope],
    scope: skill.scope,
    name: skill.name,
    with:,
    grant:,
    seen:,
    person:,
  )
  |> result.map_error(Skill)
}

/// A change of a skill that the person may use, proposed by the scope `from`
/// in which they write.
pub fn propose(
  ctx: Context,
  person: String,
  skill: Address,
  from: String,
  id: String,
  base: Int,
  files: List(skill_hub.File),
  note: String,
) -> Result(registry.Outcome, Stop) {
  use write_in <- result.try(scopes(ctx, person, rights.Write))
  use use_in <- result.try(scopes(ctx, person, rights.Use))
  skill_hub.propose(
    store(ctx),
    scopes: write_in,
    using: use_in,
    from:,
    scope: skill.scope,
    name: skill.name,
    id:,
    base:,
    files:,
    note:,
    person:,
  )
  |> result.map_error(Skill)
}

/// The proposals to the skills that the person writes, and those that their
/// scopes sent.
pub fn proposals(
  ctx: Context,
  person: String,
) -> Result(List(skill_hub.Proposal), Stop) {
  use write_in <- result.try(scopes(ctx, person, rights.Write))
  use use_in <- result.try(scopes(ctx, person, rights.Use))
  skill_hub.list_proposals(store(ctx), scopes: write_in, using: use_in)
  |> result.map_error(Skill)
}

/// One of the same proposals with its files.
pub fn proposal(
  ctx: Context,
  person: String,
  id: String,
) -> Result(#(skill_hub.Proposal, List(skill_hub.File)), Stop) {
  use write_in <- result.try(scopes(ctx, person, rights.Write))
  use use_in <- result.try(scopes(ctx, person, rights.Use))
  skill_hub.read_proposal(store(ctx), scopes: write_in, using: use_in, id:)
  |> result.map_error(Skill)
}

/// Whoever publishes the skill takes a proposal as a draft or declines it.
pub fn decide(
  ctx: Context,
  person: String,
  id: String,
  decision: skill_hub.Decision,
) -> Result(registry.Outcome, Stop) {
  use #(found, _) <- result.try(proposal(ctx, person, id))
  use Nil <- result.try(may(ctx, person, rights.Publish, found.scope))
  skill_hub.decide_proposal(
    store(ctx),
    scopes: [found.scope],
    id:,
    decision:,
    person:,
  )
  |> result.map_error(Skill)
}

/// The scopes whose skills work in a conversation of this person: those of the
/// person, or in a conversation of `team` only the team and the company.
pub fn working(
  ctx: Context,
  owner: String,
  team: Option(String),
) -> Result(List(String), Stop) {
  use usable <- result.map(scopes(ctx, owner, rights.Use))
  case team {
    None -> usable
    Some(team) ->
      list.filter(usable, fn(scope) { scope == team || scope == "company" })
  }
}

/// A person publishes in their own scope without a second pair of eyes, so what
/// is there works for nobody else, shared or not.
pub fn vouched(scope: String, owner: String, team: Option(String)) -> Bool {
  !string.starts_with(scope, "personal/")
  || { team == None && scope == "personal/" <> owner }
}

/// The version in use of one skill or agent, for the same conversation.
pub fn read_working(
  ctx: Context,
  owner: String,
  team: Option(String),
  skill: Address,
) -> Result(skill_hub.Skill, Stop) {
  use <- bool.guard(
    when: !vouched(skill.scope, owner, team),
    return: Error(Skill(skill_hub.Refused(registry.NotFound))),
  )
  use scopes <- result.try(working(ctx, owner, team))
  skill_hub.read_skill(
    store(ctx),
    scopes:,
    scope: skill.scope,
    name: skill.name,
    label: in_use,
  )
  |> result.map_error(Skill)
}

/// Only `Ok(Nil)` permits the action.
pub fn may(
  ctx: Context,
  person: String,
  action: rights.Action,
  scope: String,
) -> Result(Nil, Stop) {
  rights.check(rights.postgres(ctx.db), person:, action:, scope:)
  |> result.map_error(Rights)
}

/// Every scope in which the person may do this.
pub fn scopes(
  ctx: Context,
  person: String,
  action: rights.Action,
) -> Result(List(String), Stop) {
  rights.scopes(rights.postgres(ctx.db), person:, action:)
  |> result.map_error(Rights)
}

/// A refusal of the registry in the words of this file.
pub fn in_registry(result: Result(a, registry.Refusal)) -> Result(a, Stop) {
  result.map_error(result, fn(refusal) { Skill(skill_hub.Refused(refusal)) })
}
