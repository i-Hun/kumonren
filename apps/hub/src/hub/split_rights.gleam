//// Which agent may do a part: never one that is wider than the
//// agent of the turn that splits.

import agent_fence
import api_keys
import autonomy_store
import delegation.{type Work}
import gleam/bool
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import hub/access
import hub/agent_access
import hub/agent_chain
import hub/agent_powers
import hub/context.{type Context}
import hub/key_session
import hub/reply
import hub/skills.{type Address, Address}
import hub/split_guard
import hub/split_scope
import hub/written_agent
import identity
import pog
import rights.{type SessionRight}
import skill_hub.{type Agent}
import storage
import wisp.{type Response}

pub type Stop {
  Refused(why: String)
  Unknown
}

const not_there = "that agent is not there for this person"

const wider = "that agent may do more than yours"

/// The agent of a part as `scope/name`, "" for the one of the lead.
pub fn address(
  wanted: String,
  lead_version: String,
) -> Option(#(String, String)) {
  written_agent.executor_address(wanted, lead_version)
  |> option.map(fn(agent) { #(agent.scope, agent.name) })
}

/// The token names the version of the lead, but its tool list alone is not
/// enough: even an old grant must obey that version and the team boundary.
pub type Lead {
  Lead(
    right: SessionRight,
    team: String,
    agent: Option(Agent),
    address: Option(Address),
    depth: Int,
    root: String,
  )
}

pub fn lead(context: Context, grant: identity.Grant) -> Result(Lead, Stop) {
  let session = grant.session_id
  let denied = Error(Refused(not_there))
  use <- bool.guard(access.sandbox(context) == None, denied)
  use standing <- result.try(
    agent_chain.owner(context, session) |> result.map_error(chain_error),
  )
  let access.Standing(right:, split:, ..) = standing
  use team <- result.try(
    split_scope.of_right(right) |> option.to_result(Refused(not_there)),
  )
  use private <- result.try(may_reach_own(context, right, session))
  use <- bool.guard(!private, denied)
  use current <- result.try(
    agent_chain.check_standing(
      context,
      standing,
      grant.turn_id,
      grant.written_agent,
    )
    |> result.map_error(chain_error),
  )
  let address = option.then(grant.written_agent, written_agent.pinned_address)
  use <- bool.guard(split != None && current.depth == 0, denied)
  let may_split =
    option.map(current.agent, agent_powers.may_split) |> option.unwrap(True)
  use <- bool.guard(!may_split, denied)
  Ok(Lead(
    current.right,
    team,
    current.agent,
    address,
    current.depth,
    current.root,
  ))
}

pub fn may_create(context: Context, lead: Lead) -> Result(Lead, Stop) {
  use limit <- result.try(
    autonomy_store.delegation_depth(context.database, lead.right.person)
    |> result.map_error(fn(failure) {
      split_guard.log(failure)
      Unknown
    }),
  )
  use <- bool.guard(lead.depth >= limit, Error(Refused(not_there)))
  Ok(lead)
}

/// The parts of a personal split reach the private tools of the person. A
/// turn that compares reports has none of them, and neither has a program that
/// pays with a key of the person.
fn may_reach_own(
  context: Context,
  right: SessionRight,
  session: String,
) -> Result(Bool, Stop) {
  use <- bool.guard(right.team != None, Ok(True))
  use <- bool.guard(context.reports != [], Ok(False))
  case api_keys.payer(context.database, session_id: session) {
    Ok(payer) -> Ok(payer == None)
    Error(trouble) -> {
      key_session.log(trouble)
      Error(Unknown)
    }
  }
}

/// Whether the claim of a lead offers to split.
pub fn offered(
  context: Context,
  right: SessionRight,
  session: String,
  again: fn() -> Response,
  next: fn(Bool) -> Response,
) -> Response {
  case may_reach_own(context, right, session) {
    Ok(may) ->
      next(
        may && context.reports == [] && option.is_some(access.sandbox(context)),
      )
    Error(_) -> again()
  }
}

fn stopped(stop: written_agent.Stop) -> Stop {
  case stop {
    written_agent.NotThere -> Refused(not_there)
    written_agent.Unknown -> Unknown
  }
}

/// Use the same current publication and ceiling for discovery and dispatch.
/// Never return the description of a different version from the one checked.
pub fn check(
  context: Context,
  right: SessionRight,
  lead: Option(Agent),
  from: Option(Address),
  wanted: String,
) -> Result(String, Stop) {
  check_all(context, right, lead, from, [wanted])
  |> list.first
  |> result.unwrap(Error(Unknown))
}

/// `check` for many agents, with a fixed number of queries: one answer for each
/// of `wanted`, in its order.
fn check_all(
  context: Context,
  right: SessionRight,
  lead: Option(Agent),
  from: Option(Address),
  wanted: List(String),
) -> List(Result(String, Stop)) {
  let asked =
    list.map(wanted, fn(wanted) {
      use address <- result.try(
        written_agent.address(context, wanted) |> result.map_error(stopped),
      )
      use <- bool.guard(
        !agent_chain.same_memory_scope(from, Some(address)),
        Error(Refused("that would use a different personal agent")),
      )
      Ok(#(address.scope, address.name))
    })
  let readable = result.values(asked)
  use <- bool.guard(
    readable == [],
    list.map(asked, result.map(_, fn(_) { "" })),
  )
  let found =
    agent_access.read_all(context, right.person, right.team, readable)
    |> result.map_error(unpublished)
  use asked <- list.map(asked)
  use address <- result.try(asked)
  use found <- result.try(found)
  use text <- result.try(
    agent_access.text_of(found, address) |> result.map_error(unpublished),
  )
  use #(agent, description) <- result.try(option.to_result(
    text,
    Refused(not_there),
  ))
  case lead {
    None -> Ok(description)
    Some(lead) ->
      case agent_chain.within(agent, lead) {
        True -> Ok(description)
        False -> Error(Refused(wider))
      }
  }
}

fn unpublished(stop: skills.Stop) -> Stop {
  stopped(written_agent.unpublished(stop))
}

/// Check all requested agents while their publication and quarantine fences
/// are held by admission.
pub fn available(
  tx: pog.Connection,
  works: List(Work),
  version: String,
) -> Result(Nil, #(Work, Stop)) {
  use work <- list.try_each(works)
  case address(work.agent, version) {
    None -> Ok(Nil)
    Some(#(scope, name)) ->
      unblocked(tx, scope, name) |> result.map_error(fn(stop) { #(work, stop) })
  }
}

/// Whether the agent of a part takes no new turn.
pub fn retired(
  db: pog.Connection,
  wanted: String,
  lead_version: String,
) -> Result(Bool, storage.Failure) {
  case address(wanted, lead_version) {
    None -> Ok(False)
    Some(#(scope, name)) -> agent_fence.retired(db, scope, name)
  }
}

fn unblocked(
  db: pog.Connection,
  scope: String,
  name: String,
) -> Result(Nil, Stop) {
  let held = {
    use blocked <- result.try(agent_fence.blocked(db, scope, name))
    use retired <- result.map(agent_fence.retired(db, scope, name))
    open(blocked, retired)
  }
  case held {
    Ok(answer) -> answer
    Error(failure) -> unread(failure)
  }
}

/// A quarantined or retired agent takes no part.
fn open(blocked: Bool, retired: Bool) -> Result(Nil, Stop) {
  case blocked, retired {
    False, False -> Ok(Nil)
    True, _ -> Error(Refused("that agent is quarantined"))
    False, True -> Error(Refused("that agent is retired"))
  }
}

fn unread(failure: storage.Failure) -> Result(a, Stop) {
  split_guard.log(failure)
  Error(Unknown)
}

/// `unblocked` for many agents, given as scope and name, in two queries.
fn all_unblocked(
  db: pog.Connection,
  agents: List(#(#(String, String), String)),
) -> Result(List(#(#(String, String), String)), Stop) {
  use <- bool.guard(agents == [], Ok([]))
  let held = {
    use blocked <- result.try(agent_fence.all_quarantined(db))
    use retired <- result.map(agent_fence.current_retirements(db))
    #(
      set.from_list(blocked),
      set.from_list(list.map(retired, fn(one) { #(one.0, one.1) })),
    )
  }
  case held {
    Error(failure) -> unread(failure)
    Ok(#(blocked, retired)) ->
      Ok(
        list.filter(agents, fn(agent) {
          open(set.contains(blocked, agent.0), set.contains(retired, agent.0))
          == Ok(Nil)
        }),
      )
  }
}

/// Only turns actually granted the tool learn about specialists.
pub fn of_claim(
  context: Context,
  right: SessionRight,
  written: Option(written_agent.Answering),
  tools: List(String),
  next: fn(List(#(String, json.Json))) -> Response,
) -> Response {
  use <- bool.lazy_guard(!list.contains(tools, agent_powers.split_task), fn() {
    next([])
  })
  let lead = option.map(written, fn(answering) { answering.agent })
  let own =
    option.then(written, fn(answering) {
      written_agent.pinned_address(answering.version)
    })
  let mode = case lead {
    Some(agent) if agent.delegation == skill_hub.prefer -> "prefer"
    Some(agent) if agent.delegation == skill_hub.orchestrator -> "orchestrator"
    _ -> "auto"
  }
  let candidates =
    skills.list_working(context, right.person, right.team, agents: True)
  let listed = {
    use found <- result.try(candidates |> result.replace_error(Unknown))
    let others =
      list.filter(found, fn(card) {
        own != Some(Address(written_agent.catalog_scope(card.scope), card.name))
      })
    let names = list.map(others, fn(card) { card.scope <> "/" <> card.name })
    let checked = check_all(context, right, lead, own, names)
    use eligible <- result.try(
      list.zip(others, checked)
      |> list.try_map(fn(pair) {
        let #(card, answer) = pair
        case answer {
          Ok(description) -> Ok(Some(#(#(card.scope, card.name), description)))
          Error(Refused(_)) -> Ok(None)
          Error(Unknown) -> Error(Unknown)
        }
      }),
    )
    use open <- result.map(all_unblocked(
      context.database,
      option.values(eligible),
    ))
    use #(#(scope, name), description) <- list.map(open)
    json.object([
      #("agent", json.string(scope <> "/" <> name)),
      #("description", json.string(string.slice(description, 0, 200))),
    ])
  }
  case listed {
    Error(_) -> reply.problem("try_again", 503)
    Ok(entries) -> {
      let advice =
        json.object([
          #("mode", json.string(mode)),
          #("specialists", json.preprocessed_array(entries)),
        ])
      next([#("delegation", advice)])
    }
  }
}

fn chain_error(reason: agent_chain.Refusal) -> Stop {
  case reason {
    agent_chain.Denied -> Refused(not_there)
    agent_chain.Unknown -> Unknown
  }
}

/// Recovery uses the persisted edge; this does not grant a new split tool.
pub fn resume(
  context: Context,
  split: delegation.Split,
  part: delegation.Part,
) -> Result(agent_chain.Authority, Stop) {
  use lead <- result.try(
    agent_chain.stored(context, split) |> result.map_error(chain_error),
  )
  case address(part.agent, split.lead_agent) {
    None -> Ok(lead)
    Some(#(scope, name)) ->
      check(
        context,
        lead.right,
        lead.agent,
        written_agent.pinned_address(split.lead_agent),
        scope <> "/" <> name,
      )
      |> result.replace(lead)
  }
}
