//// Who may choose a Skill Hub agent and which version answers.
//// The agent grants no rights: check what it names for the conversation owner.

import agent_fence
import audit
import gleam/bool
import gleam/dict
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/agent_access
import hub/agent_scope
import hub/context.{type Context}
import hub/skills.{type Address, Address, Rights, Skill}
import hub/written_agent_pin
import identity
import pog
import registry
import rights.{type SessionRight}
import sessions
import skill_hub.{type Agent}
import storage
import wisp

/// The kind of the event that says which version answers in a turn.
pub const kind = written_agent_pin.kind

/// Why there is no agent.
pub type Stop {
  /// Gone, or not for this person: both look the same.
  NotThere
  /// Nobody knows now.
  Unknown
}

/// The agent of one turn. `version` is `scope/name:number`, as in the token.
pub type Answering {
  Answering(name: String, version: String, agent: Agent)
}

pub fn address(context: Context, wanted: String) -> Result(Address, Stop) {
  // An installation that compares reports has no other agent.
  use <- bool.guard(context.reports != [], Error(NotThere))
  parse_address(wanted) |> option.to_result(NotThere)
}

/// Reads `scope/name`.
pub fn parse_address(wanted: String) -> Option(Address) {
  use #(scope, name) <- option.map(split_last(wanted, "/"))
  Address(catalog_scope(scope), name)
}

pub const catalog_scope = agent_scope.catalogue

/// Whether this address names a personal agent rather than a shared one.
pub fn is_personal(address: Address) -> Bool {
  personal_scope(address.scope)
}

pub const personal_scope = agent_scope.is_personal

/// The agent of the conversation and since when.
pub fn chosen(
  context: Context,
  session_id: String,
) -> Result(Option(#(Address, Timestamp)), Stop) {
  skill_hub.chosen_agents(context.database, [session_id])
  |> result.map(fn(found) {
    dict.get(found, session_id)
    |> option.from_result
    |> option.map(fn(agent) {
      #(Address(catalog_scope(agent.scope), agent.name), agent.chosen_at)
    })
  })
  |> result.map_error(refused)
}

pub fn of_conversation(
  context: Context,
  session_id: String,
) -> Result(Option(String), Stop) {
  chosen(context, session_id)
  |> result.map(
    option.map(_, fn(found) {
      let #(agent, _) = found
      agent.scope <> "/" <> agent.name
    }),
  )
}

/// Resolve `scope/name` only if this person may start work with the agent in
/// their own conversation or one of a team, given as a scope.
pub fn may_choose(
  context: Context,
  person_id: String,
  team: Option(String),
  wanted: String,
) -> Result(Address, Stop) {
  use agent <- result.try(may_use(context, person_id, team, wanted))
  use Nil <- result.map(in_service(context.database, agent))
  agent
}

/// A retired agent takes no new turn.
pub fn in_service(
  database: pog.Connection,
  agent: Address,
) -> Result(Nil, Stop) {
  case agent_fence.retired(database, agent.scope, agent.name) {
    Ok(False) -> Ok(Nil)
    Ok(True) -> Error(NotThere)
    Error(failure) -> Error(failed(failure))
  }
}

/// `may_choose` for work that has started already: it goes on when the agent
/// is retired meanwhile.
pub fn may_use(
  context: Context,
  person_id: String,
  team: Option(String),
  wanted: String,
) -> Result(Address, Stop) {
  use agent <- result.try(address(context, wanted))
  use _ <- result.try(published(context, person_id, team, agent))
  use stopped <- result.try(
    agent_fence.blocked(context.database, agent.scope, agent.name)
    |> result.map_error(failed),
  )
  use <- bool.guard(stopped, Error(NotThere))
  Ok(agent)
}

/// The version in use, when the person of the conversation may use the agent.
pub fn published(
  context: Context,
  owner: String,
  team: Option(String),
  agent: Address,
) -> Result(skill_hub.Skill, Stop) {
  agent_access.read(context, owner, team, agent)
  |> result.map_error(fn(stop) {
    case stop {
      Skill(refusal) -> skill_refused(refusal)
      skills.MergeChanged -> broken("curator merge eligibility changed")
      Rights(rights.NotFound) | Rights(rights.Denied) -> NotThere
      Rights(rights.TryAgain) -> Unknown
      Rights(rights.Invalid(_))
      | Rights(rights.TeamExists)
      | Rights(rights.RoleChanged)
      | Rights(rights.LastAdministrator)
      | Rights(rights.AdministratorExists)
      | Rights(rights.Failed(_)) -> broken(string.inspect(stop))
    }
  })
}

/// The written agent of a turn that an engine claimed, or nothing when the
/// agent that everybody has answers. The person must still be allowed to use it.
///
/// An unpinned turn takes the version in use. Reclaims and completed
/// continuations keep the version already in their journal.
pub fn at_claim(
  context: Context,
  right: SessionRight,
  session_id: String,
  turn_id: String,
  claim_number: Int,
) -> Result(Option(Answering), Stop) {
  use <- bool.guard(context.reports != [], Ok(None))
  use chosen <- result.try(chosen(context, session_id))
  case chosen {
    None -> Ok(None)
    Some(#(agent, since)) -> {
      let current = published(context, right.person, right.team, agent)
      use pin <- result.try({
        use transaction <- storage.transaction(
          context.database,
          on_failure: failed,
        )
        use _ <- result.try(
          sessions.lock_claim(transaction, session_id, turn_id, claim_number)
          |> result.replace_error(Unknown),
        )
        use events <- result.try(
          audit.events(transaction, turn_id) |> result.map_error(failed),
        )
        use <- bool.guard(opened_before(events, since), Ok(None))
        use current <- result.try(current)
        case written_agent_pin.recorded(events) {
          Some(pin) -> Ok(Some(pin))
          None -> {
            use Nil <- result.try(in_service(transaction, agent))
            let pin =
              written_agent_pin.event(turn_id, agent.scope, agent.name, current)
            audit.record(transaction, pin)
            |> result.replace(Some(pin))
            |> result.map_error(failed)
          }
        }
      })
      case pin {
        None -> Ok(None)
        Some(pin) -> {
          use #(address, number, sha) <- result.try(event_version(pin))
          use <- bool.guard(address != agent, Error(NotThere))
          use text <- result.map(load(
            context.database,
            agent,
            number,
            Some(sha),
          ))
          Some(Answering(agent.name, named_version(agent, number), text))
        }
      }
    }
  }
}

/// First messages and executors save their choice before opening the turn.
/// Branches copy no turn events, so their inherited choice also comes first.
/// An older turn must keep the default even if a legacy message chose later.
fn opened_before(events: List(audit.Recorded), since: Timestamp) -> Bool {
  case events {
    [opened, ..] -> timestamp.compare(opened.created_at, since) == order.Lt
    [] -> False
  }
}

fn event_version(pin: audit.Event) -> Result(#(Address, Int, String), Stop) {
  use #(scope, name, version, sha) <- result.map(
    written_agent_pin.version(pin) |> result.replace_error(NotThere),
  )
  #(Address(scope, name), version, sha)
}

fn named_version(agent: Address, number: Int) -> String {
  agent.scope <> "/" <> agent.name <> ":" <> int.to_string(number)
}

/// The audited pin of completed work, with its original facts for the successor.
pub fn retained(
  tx: pog.Connection,
  turn: String,
) -> Result(Option(#(String, audit.Event)), Stop) {
  use events <- result.try(audit.events(tx, turn) |> result.map_error(failed))
  case written_agent_pin.recorded(events) {
    None -> Ok(None)
    Some(pin) -> {
      use #(agent, number, sha) <- result.try(event_version(pin))
      use _ <- result.map(load(tx, agent, number, Some(sha)))
      Some(#(named_version(agent, number), pin))
    }
  }
}

pub fn of(
  context: Context,
  grant: identity.Grant,
) -> Result(Option(Agent), Stop) {
  case grant.written_agent {
    None -> Ok(None)
    Some(named) -> version(context, named) |> result.map(Some)
  }
}

/// The agent of a version named as `scope/name:number`.
pub fn version(context: Context, named: String) -> Result(Agent, Stop) {
  use #(agent, number) <- result.try(
    pinned(named) |> option.to_result(NotThere),
  )
  load(context.database, agent, number, None)
}

/// Opens the identity pinned into a turn, without the publication revision.
pub fn pinned_address(named: String) -> Option(Address) {
  pinned(named) |> option.map(fn(parts) { parts.0 })
}

pub fn pinned(named: String) -> Option(#(Address, Int)) {
  use #(agent, number) <- option.then(split_last(named, ":"))
  use agent <- option.then(parse_address(agent))
  use number <- option.map(int.parse(number) |> option.from_result)
  #(agent, number)
}

/// A part with no explicit assignment inherits the lead's agent.
pub fn executor_address(wanted: String, lead: String) -> Option(Address) {
  case wanted {
    "" -> pinned_address(lead)
    _ -> parse_address(wanted)
  }
}

/// The version in use of the agent `scope/name`, when the person of the
/// conversation may use it.
pub fn usable(
  context: Context,
  right: SessionRight,
  agent: Address,
) -> Result(#(Agent, String), Stop) {
  use found <- result.try(published(context, right.person, right.team, agent))
  use text <- result.map(
    skill_hub.agent(found.files) |> option.to_result(NotThere),
  )
  #(text, found.description)
}

fn load(
  database: pog.Connection,
  agent: Address,
  version: Int,
  sha: Option(String),
) -> Result(Agent, Stop) {
  use found <- result.try(
    skill_hub.inspect(
      skill_hub.postgres(database),
      scopes: [agent.scope],
      scope: agent.scope,
      name: agent.name,
      version:,
    )
    |> result.map_error(skill_refused),
  )
  use <- bool.guard(
    option.is_some(sha) && sha != Some(found.sha256),
    Error(NotThere),
  )
  case skill_hub.agent(found.files) {
    Some(agent) -> Ok(agent)
    None -> {
      // The hub has a tool less than when it was published, for example.
      wisp.log_error("written agent: the check refuses a version in use")
      Error(NotThere)
    }
  }
}

/// What stands before and after the last `separator`.
fn split_last(text: String, separator: String) -> Option(#(String, String)) {
  case list.reverse(string.split(text, separator)) {
    [last, first, ..more] ->
      Some(#(string.join(list.reverse([first, ..more]), separator), last))
    _ -> None
  }
}

pub fn refused(refusal: registry.Refusal) -> Stop {
  case refusal {
    registry.NotFound | registry.Invalid(_) -> NotThere
    registry.TryAgain -> Unknown
    registry.DraftExists(_)
    | registry.VersionNotNext(_)
    | registry.ReviewBusy(_)
    | registry.WrongState(_)
    | registry.TextChanged
    | registry.LabelMoved
    | registry.Failed(_) -> broken(string.inspect(refusal))
  }
}

fn skill_refused(refusal: skill_hub.Refusal) -> Stop {
  case refusal {
    skill_hub.Refused(refusal) -> refused(refusal)
    skill_hub.NeverChecked -> NotThere
    skill_hub.CheckFailed(_)
    | skill_hub.AccessChanged
    | skill_hub.ProposalIdReused
    | skill_hub.AlreadyDecided -> broken(string.inspect(refusal))
  }
}

fn failed(failure: storage.Failure) -> Stop {
  case failure {
    storage.Unavailable -> Unknown
    storage.Constraint(_) | storage.Defect(_) -> broken(string.inspect(failure))
  }
}

fn broken(detail: String) -> Stop {
  wisp.log_error("written agent: " <> detail)
  Unknown
}

/// The engine puts the instructions below its own rules.
pub fn to_json(written: Answering) -> json.Json {
  json.object([
    #("name", json.string(written.name)),
    #("instructions", json.string(written.agent.instructions)),
    #("skills", json.bool(written.agent.skills != [])),
  ])
}
