//// Authority of a synchronous hop. The child has only a text model, even
//// when both agents have other powers. Neither token goes to the provider.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/agent_powers
import hub/context.{type Context}
import hub/model_choice
import hub/purpose
import hub/skills.{type Address, Address}
import hub/split_guard
import hub/turn_access
import hub/written_agent
import identity
import pog
import rights
import sessions
import skill_hub
import storage
import task_models

pub const seconds = 60

pub const advisor_unavailable = "not asked: advisor model unavailable"

pub type Mode {
  Specialist
  Advisor
}

pub type Selection {
  Selection(mode: Mode, choice: purpose.Choice)
}

pub fn kind(mode: Mode) -> String {
  case mode {
    Specialist -> "specialist"
    Advisor -> purpose.advisor
  }
}

pub type Target {
  Target(address: Address, version: Int, instructions: String)
}

pub type Hop {
  Hop(
    parent: identity.Grant,
    parent_token: String,
    person: String,
    target: Target,
    child: identity.Grant,
    token: String,
  )
}

pub type Refusal {
  Denied
  Unavailable
}

pub fn begin(
  context: Context,
  parent: identity.Grant,
  parent_token: String,
  right: rights.SessionRight,
  name: String,
) -> Result(Hop, Refusal) {
  use <- bool.guard(
    context.reports != []
      || parent.agent != "personal"
      || right.team != None
      || !identity.allows_tool(parent, agent_powers.ask_agent)
      || !identity.allows_model(parent, context.model),
    Error(Denied),
  )
  use executor <- result.try(
    split_guard.part_of(context, parent.session_id, parent.turn_id)
    |> result.replace_error(Unavailable),
  )
  use <- bool.guard(executor != None, Error(Denied))
  use address <- result.try(case string.split(name, "/") {
    ["team", team, agent] if team != "" && agent != "" ->
      Ok(Address("team/" <> team, agent))
    _ -> Error(Denied)
  })
  use Nil <- result.try(caller(context, parent, right.person, name))
  use found <- result.try(visible(context, right.person, address))
  use agent <- result.try(
    skill_hub.agent(found.files) |> option.to_result(Denied),
  )
  let target =
    Target(address:, version: found.version, instructions: agent.instructions)
  let child =
    identity.Grant(
      ..parent,
      turn_id: crypto.strong_random_bytes(16) |> bit_array.base16_encode,
      agent: "team",
      tools: [],
      written_agent: Some(name <> ":" <> int.to_string(found.version)),
    )
  use token <- result.map(
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      child,
      int.min(seconds, context.turn_seconds),
    )
    |> result.replace_error(Unavailable),
  )
  Hop(parent:, parent_token:, person: right.person, target:, child:, token:)
}

/// Only a verified publication gets this route. The personal caller owns
/// the setting, not the team publishing the agent. Neither grant changes.
pub fn route(
  catalogue: Context,
  parent: Context,
  hop: Hop,
  id: String,
  mode: Mode,
) -> Result(#(Context, Selection), sessions.Refusal) {
  let db = catalogue.database
  let scope = "person/" <> hop.person
  use choice <- result.try(case mode {
    Specialist -> purpose.pin(db, scope, kind(mode), id, parent.model, "lead")
    Advisor -> {
      use setting <- result.try(explicit(db, scope))
      use choice <- result.try(option.to_result(
        setting,
        sessions.ModelUnavailable,
      ))
      use previous <- result.try(
        task_models.pinned(db, scope, kind(mode), id)
        |> result.map_error(purpose.refused),
      )
      use <- bool.guard(
        option.is_some(previous)
          && previous != Some(#(choice.model, choice.source)),
        Error(sessions.ModelUnavailable),
      )
      Ok(choice)
    }
  })
  use selected <- result.map(
    model_choice.scoped(catalogue, choice.model)
    |> option.to_result(sessions.ModelUnavailable),
  )
  #(split_guard.budget(selected, parent), Selection(mode, choice))
}

fn explicit(
  db: pog.Connection,
  scope: String,
) -> Result(option.Option(purpose.Choice), sessions.Refusal) {
  use settings <- result.map(
    task_models.purposes(db, scope) |> result.map_error(purpose.refused),
  )
  purpose.configured(settings, purpose.advisor)
}

/// A saved answer is not authority to use a model the person has since changed.
pub fn current(
  db: pog.Connection,
  person: String,
  selection: Selection,
) -> Result(Bool, sessions.Refusal) {
  case selection.mode {
    Specialist -> Ok(True)
    Advisor -> {
      use chosen <- result.map(explicit(db, "person/" <> person))
      chosen == Some(selection.choice)
    }
  }
}

/// Freeze an advisor choice in the receipt transaction, even on a racing replay.
pub fn freeze(
  db: pog.Connection,
  scope: String,
  id: String,
  selection: Selection,
) -> Result(Bool, sessions.Refusal) {
  case selection.mode {
    Specialist -> Ok(True)
    Advisor -> {
      let choice = selection.choice
      use pinned <- result.map(
        task_models.pin(
          db,
          scope,
          purpose.advisor,
          id,
          choice.model,
          choice.source,
        )
        |> result.map_error(purpose.refused),
      )
      pinned == #(choice.model, choice.source)
    }
  }
}

/// The agent named by the signed parent must still be usable. A written
/// caller has to opt in, and cannot ask itself under another version.
fn caller(
  context: Context,
  parent: identity.Grant,
  person: String,
  target: String,
) -> Result(Nil, Refusal) {
  case parent.written_agent {
    None -> Ok(Nil)
    Some(named) -> {
      use choice <- result.try(
        written_agent.of_conversation(context, parent.session_id)
        |> result.map_error(fn(stop) {
          case stop {
            written_agent.NotThere -> Denied
            written_agent.Unknown -> Unavailable
          }
        }),
      )
      use name <- result.try(option.to_result(choice, Denied))
      use <- bool.guard(name == target, Error(Denied))
      use address <- result.try(
        written_agent.address(context, name) |> result.replace_error(Denied),
      )
      use found <- result.try(visible(context, person, address))
      use <- bool.guard(
        named != name <> ":" <> int.to_string(found.version),
        Error(Denied),
      )
      case skill_hub.agent(found.files) {
        Some(agent) ->
          case agent_powers.may_ask(agent) {
            True -> Ok(Nil)
            False -> Error(Denied)
          }
        None -> Error(Denied)
      }
    }
  }
}

fn visible(
  context: Context,
  person: String,
  address: Address,
) -> Result(skill_hub.Skill, Refusal) {
  case written_agent.published(context, person, None, address) {
    Ok(found) -> Ok(found)
    Error(written_agent.NotThere) -> Error(Denied)
    Error(written_agent.Unknown) -> Error(Unavailable)
  }
}

/// Only an engine heartbeat may extend the lease while the provider blocks.
/// Release the lock before checking access or waiting for the provider.
fn owns_claim(context: Context, parent: identity.Grant) -> Bool {
  let locked = {
    use transaction <- storage.transaction(context.database, on_failure: fn(_) {
      sessions.TryAgain
    })
    sessions.lock_claim(
      transaction,
      parent.session_id,
      parent.turn_id,
      parent.claim_number,
    )
  }
  result.is_ok(locked)
}

/// Check both tokens, the live owner and both publications before sending
/// and before releasing even a cached answer.
pub fn live(context: Context, hop: Hop) -> Bool {
  let Hop(parent:, parent_token:, child:, token:, person:, target:) = hop
  let verify = identity.verify_turn_token
  let name = target.address.scope <> "/" <> target.address.name
  verify(context.turn_key, context.clock, parent_token, parent.turn_id)
  == Ok(parent)
  && verify(context.turn_key, context.clock, token, child.turn_id) == Ok(child)
  && owns_claim(context, parent)
  && case turn_access.authority(context, parent) {
    Ok(allowed) -> allowed.right.person == person && allowed.right.team == None
    Error(_) -> False
  }
  && caller(context, parent, person, name) == Ok(Nil)
  && case visible(context, person, target.address) {
    Ok(found) -> found.version == target.version
    Error(_) -> False
  }
}
