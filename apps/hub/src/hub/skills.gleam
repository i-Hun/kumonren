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
import hub/curator/review
import hub/launcher_setting
import hub/skill_identity as identity
import hub/working_scope
import pog
import registry
import rights
import skill_curator
import skill_hub
import storage

/// Where a skill is: its owner and its name.
pub type Address {
  Address(scope: String, name: String)
}

/// Why something was not shown or a step not taken.
pub type Stop {
  Rights(rights.Refusal)
  Skill(skill_hub.Refusal)
  MergeChanged
}

/// Checks no right: the caller has to ask `may` for `Write` first.
pub fn history(
  context: Context,
  skill: Address,
) -> Result(registry.History, Stop) {
  registry.read_history(
    registry.postgres(context.database),
    scopes: [skill.scope],
    record: registry.Record(skill.scope, registry.Skill, skill.name),
  )
  |> in_registry
}

/// The number of the last move of the label, 0 when it never moved.
pub fn moves(history: registry.History) -> Int {
  list.fold(history.moves, 0, fn(last, move) {
    case move.label == working_scope.in_use {
      True -> int.max(last, move.number)
      False -> last
    }
  })
}

/// The version in use, `None` when the label never moved.
pub fn current(history: registry.History) -> Option(Int) {
  let last = moves(history)
  history.moves
  |> list.find(fn(move) {
    move.label == working_scope.in_use && move.number == last
  })
  |> result.map(fn(move) { move.version })
  |> option.from_result
}

/// The store of the Skill Hub, with what an agent can ask for here.
pub fn store(context: Context) -> skill_hub.Store {
  offering(context, skill_hub.postgres(context.database))
}

fn offering(context: Context, store: skill_hub.Store) -> skill_hub.Store {
  let offered = case context.sandbox {
    Some(sandbox) -> sandbox.offered
    None -> launcher_setting.nothing()
  }
  skill_hub.offering(store, #(offered.images, offered.sizes))
}

/// For whoever writes in the scope. Unfinished files are saved too.
pub fn save(
  context: Context,
  person: String,
  skill: Address,
  version: Int,
  files: List(skill_hub.File),
  seen: Option(String),
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(may(context, person, rights.Write, skill.scope))
  skill_hub.save_draft(
    store(context),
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
  context: Context,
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
  use Nil <- result.try(may(context, person, action, skill.scope))
  let change = fn(store) {
    skill_hub.change_state(
      store,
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
  case
    step == registry.Publish && !string.starts_with(skill.scope, "personal/")
  {
    True -> {
      use transaction <- reviewed(context.database, skill, version, None)
      change(offering(context, skill_curator.in_transaction(transaction)))
    }
    False -> change(store(context))
  }
}

/// Moves the label for whoever may publish. An older version is a rollback.
pub fn put_to_use(
  context: Context,
  person: String,
  skill: Address,
  version: Int,
  seen: Int,
  resource: Option(String),
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(may(context, person, rights.Publish, skill.scope))
  let record = registry.Record(skill.scope, registry.Skill, skill.name)
  let move = fn(store) {
    registry.move_label(
      store,
      scopes: [skill.scope],
      record:,
      label: working_scope.in_use,
      version:,
      seen:,
      person:,
    )
    |> in_registry
  }
  case string.starts_with(skill.scope, "personal/") && resource == None {
    True -> move(registry.postgres(context.database))
    False -> {
      use tx <- reviewed(context.database, skill, version, Some(seen))
      use Nil <- result.try(in_registry(identity.check(tx, record, resource)))
      move(registry.in_transaction(tx))
    }
  }
}

fn reviewed(
  database: pog.Connection,
  skill: Address,
  version: Int,
  seen: Option(Int),
  write: fn(pog.Connection) -> Result(registry.Outcome, Stop),
) -> Result(registry.Outcome, Stop) {
  use transaction <- storage.transaction(database, release_failed)
  use outcome <- result.try(write(transaction))
  let personal = string.starts_with(skill.scope, "personal/")
  use <- bool.guard(personal || outcome == registry.Repeated, Ok(outcome))
  use eligible <- result.try(
    review.eligible(transaction, skill.scope, skill.name, version, seen)
    |> result.map_error(release_failed),
  )
  use <- bool.guard(!eligible, Error(MergeChanged))
  Ok(outcome)
}

fn release_failed(failure: storage.Failure) -> Stop {
  let refusal = case failure {
    storage.Unavailable -> registry.TryAgain
    storage.Constraint(detail) | storage.Defect(detail) ->
      registry.Failed(detail)
  }
  Skill(skill_hub.Refused(refusal))
}

/// With whom the skill was shared and when, for whoever writes in its scope.
pub fn access(
  context: Context,
  person: String,
  skill: Address,
) -> Result(List(skill_hub.AccessChange), Stop) {
  use Nil <- result.try(may(context, person, rights.Write, skill.scope))
  skill_hub.list_access(
    store(context),
    scopes: [skill.scope],
    scope: skill.scope,
    name: skill.name,
  )
  |> result.map_error(Skill)
}

/// Lets the scope `with` use the skill, or takes that back. Whether there is
/// such a scope is not asked: the answer would show hidden teams.
pub fn share(
  context: Context,
  person: String,
  skill: Address,
  with: String,
  grant: skill_hub.Grant,
  seen: Int,
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(may(context, person, rights.Publish, skill.scope))
  skill_hub.change_access(
    store(context),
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
  context: Context,
  person: String,
  skill: Address,
  from: String,
  id: String,
  base: Int,
  files: List(skill_hub.File),
  note: String,
) -> Result(registry.Outcome, Stop) {
  use write_in <- result.try(scopes(context, person, rights.Write))
  use use_in <- result.try(scopes(context, person, rights.Use))
  skill_hub.propose(
    store(context),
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
  context: Context,
  person: String,
) -> Result(List(skill_hub.Proposal), Stop) {
  use write_in <- result.try(scopes(context, person, rights.Write))
  use use_in <- result.try(scopes(context, person, rights.Use))
  skill_hub.list_proposals(store(context), scopes: write_in, using: use_in)
  |> result.map_error(Skill)
}

/// One of the same proposals with its files.
pub fn proposal(
  context: Context,
  person: String,
  id: String,
) -> Result(#(skill_hub.Proposal, List(skill_hub.File)), Stop) {
  use write_in <- result.try(scopes(context, person, rights.Write))
  use use_in <- result.try(scopes(context, person, rights.Use))
  skill_hub.read_proposal(store(context), scopes: write_in, using: use_in, id:)
  |> result.map_error(Skill)
}

/// Whoever publishes the skill takes a proposal as a draft or declines it.
pub fn decide(
  context: Context,
  person: String,
  id: String,
  decision: skill_hub.Decision,
) -> Result(registry.Outcome, Stop) {
  use #(found, _) <- result.try(proposal(context, person, id))
  use Nil <- result.try(may(context, person, rights.Publish, found.scope))
  skill_hub.decide_proposal(
    store(context),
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
  context: Context,
  owner: String,
  team: Option(String),
) -> Result(List(String), Stop) {
  use usable <- result.map(scopes(context, owner, rights.Use))
  working_scope.for_conversation(usable, team)
}

/// Published cards for a conversation, including what was shared with it.
pub fn list_working(
  context: Context,
  person: String,
  team: Option(String),
  agents agents: Bool,
) -> Result(List(skill_hub.Found), Stop) {
  use scopes <- result.try(working(context, person, team))
  use found <- result.map(
    skill_hub.find_skills(
      store(context),
      scopes:,
      label: working_scope.in_use,
      words: "",
    )
    |> result.map_error(Skill),
  )
  list.filter(found, fn(one) {
    one.agent == agents && working_scope.vouched(one.scope, person, team)
  })
}

/// The version in use of one skill or agent, for the same conversation.
pub fn read_working(
  context: Context,
  owner: String,
  team: Option(String),
  skill: Address,
) -> Result(skill_hub.Skill, Stop) {
  use <- bool.guard(
    when: !working_scope.vouched(skill.scope, owner, team),
    return: Error(Skill(skill_hub.Refused(registry.NotFound))),
  )
  use scopes <- result.try(working(context, owner, team))
  skill_hub.read_skill(
    store(context),
    scopes:,
    scope: skill.scope,
    name: skill.name,
    label: working_scope.in_use,
  )
  |> result.map_error(Skill)
}

/// Only `Ok(Nil)` permits the action.
pub fn may(
  context: Context,
  person: String,
  action: rights.Action,
  scope: String,
) -> Result(Nil, Stop) {
  rights.check(rights.postgres(context.database), person:, action:, scope:)
  |> result.map_error(Rights)
}

/// Every scope in which the person may do this.
pub fn scopes(
  context: Context,
  person: String,
  action: rights.Action,
) -> Result(List(String), Stop) {
  rights.scopes(rights.postgres(context.database), person:, action:)
  |> result.map_error(Rights)
}

/// A refusal of the registry in the words of this file.
pub fn in_registry(result: Result(a, registry.Refusal)) -> Result(a, Stop) {
  result.map_error(result, fn(refusal) { Skill(skill_hub.Refused(refusal)) })
}
