//// The signed turn pins instructions, not access. Follow persisted executor
//// edges by session AND turn: later messages in a task are not executors.

import agent_fence
import delegation.{type Split}
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import hub/access
import hub/agent_powers
import hub/agent_scope
import hub/context.{type Context}
import hub/skills.{type Address, Address}
import hub/split_guard
import hub/split_scope
import hub/written_agent
import rights.{type SessionRight}
import sandbox
import skill_hub.{type Agent}

pub type Refusal {
  Denied
  Unknown
}

pub type Authority {
  Authority(
    right: SessionRight,
    agent: Option(Agent),
    hosts: List(Option(List(String))),
    /// The agent of the turn and all its leads, see `agent_scope.own` for one
    /// that nobody published.
    agents: List(Address),
    depth: Int,
    root: String,
  )
}

fn refused(reason: written_agent.Stop) -> Refusal {
  case reason {
    written_agent.NotThere -> Denied
    written_agent.Unknown -> Unknown
  }
}

/// Check the pinned powers against the live publication. A new publication
/// may take a power away, but cannot add one to a running turn.
fn live_agent(
  context: Context,
  right: SessionRight,
  version: String,
) -> Result(Agent, Refusal) {
  use #(name, _) <- result.try(
    string.split_once(version, ":") |> result.replace_error(Denied),
  )
  use address <- result.try(
    written_agent.address(context, name) |> result.map_error(refused),
  )
  use current <- result.try(
    written_agent.published(context, right.person, right.team, address)
    |> result.map_error(refused),
  )
  use blocked <- result.try(
    agent_fence.blocked(context.database, address.scope, address.name)
    |> result.replace_error(Unknown),
  )
  use <- bool.guard(blocked, Error(Denied))
  use live <- result.try(
    skill_hub.agent(current.files) |> option.to_result(Denied),
  )
  use <- bool.guard(
    version == name <> ":" <> int.to_string(current.version),
    Ok(live),
  )
  use pinned <- result.try(
    written_agent.version(context, version) |> result.map_error(refused),
  )
  use <- bool.guard(
    !within(pinned, live)
      || { agent_powers.may_split(pinned) && !agent_powers.may_split(live) }
      || { agent_powers.may_ask(pinned) && !agent_powers.may_ask(live) }
      || !hosts_within(pinned.hosts, live.hosts),
    Error(Denied),
  )
  Ok(pinned)
}

fn hosts_within(
  pinned: Option(List(String)),
  live: Option(List(String)),
) -> Bool {
  case pinned, live {
    _, None -> True
    None, Some(_) -> False
    // Each pinned rule has to be within a live one, as `a.x` is within `*.x`.
    Some(hosts), Some(allowed) -> {
      let shared = sandbox.both(Some(hosts), Some(allowed)) |> option.unwrap([])
      list.all(hosts, list.contains(shared, _))
    }
  }
}

/// An executor may send what it reads back to the lead. A named personal
/// agent can neither send to nor receive from a different memory namespace.
pub fn same_memory_scope(
  left: Option(Address),
  right: Option(Address),
) -> Bool {
  left == right || { !personal(left) && !personal(right) }
}

fn personal(agent: Option(Address)) -> Bool {
  option.map(agent, written_agent.is_personal) == Some(True)
}

/// Every tool and skill of the executor must be allowed by its caller.
pub fn within(executor: Agent, lead: Agent) -> Bool {
  list.all(executor.tools, fn(tool) {
    list.contains(lead.tools, tool)
    || case string.split(tool, "/") {
      [server, _] -> list.contains(lead.tools, server <> "/*")
      _ -> False
    }
  })
  && list.all(executor.skills, list.contains(lead.skills, _))
}

pub fn owner(
  context: Context,
  session: String,
) -> Result(access.Standing, Refusal) {
  access.standing(context, session)
  |> result.map_error(fn(reason) {
    case reason {
      access.Unknown -> Unknown
      access.NotActive | access.KeyEnded -> Denied
    }
  })
}

pub fn check(
  context: Context,
  right: SessionRight,
  session: String,
  turn: String,
  written: Option(String),
) -> Result(Authority, Refusal) {
  use split <- result.try(
    split_guard.split_of(context, session) |> result.replace_error(Unknown),
  )
  check_standing(context, access.Standing(session, right, split), turn, written)
}

/// `check` straight after `owner`, with what it has read.
pub fn check_standing(
  context: Context,
  standing: access.Standing,
  turn: String,
  written: Option(String),
) -> Result(Authority, Refusal) {
  walk(context, standing, turn, written, set.new(), False)
}

fn walk(
  context: Context,
  standing: access.Standing,
  turn: String,
  written: Option(String),
  visited: Set(String),
  ancestor: Bool,
) -> Result(Authority, Refusal) {
  let access.Standing(session_id: session, right:, split:) = standing
  use <- bool.guard(set.contains(visited, turn), Error(Denied))
  use agent <- result.try(case written {
    None -> Ok(None)
    Some(version) -> live_agent(context, right, version) |> result.map(Some)
  })
  let hosts = option.then(agent, fn(agent) { agent.hosts })
  let named = case written {
    None -> {
      let #(scope, name) = agent_scope.own(right.person, right.team)
      [Address(scope, name)]
    }
    Some(version) ->
      written_agent.pinned_address(version)
      |> option.map(list.wrap)
      |> option.unwrap([])
  }
  use part <- result.try(
    split_guard.bound(context, split, session, turn)
    |> result.replace_error(Unknown),
  )
  case part {
    None if ancestor && split != None -> Error(Denied)
    None -> Ok(Authority(right, agent, [hosts], named, 0, turn))
    Some(split) -> {
      use live <- result.try(
        split_guard.may_work(context, split) |> result.replace_error(Unknown),
      )
      use <- bool.guard(
        !live || !split_scope.matches(split, right),
        Error(Denied),
      )
      use work <- result.try(
        list.find(split.parts, fn(part) { part.session_id == session })
        |> result.replace_error(Denied),
      )
      use _ <- result.try(executor_address(split, work, written))
      use parent <- result.try(caller(context, split, set.insert(visited, turn)))
      use <- bool.guard(!permitted(agent, parent.agent), Error(Denied))
      let effective =
        rights.SessionRight(
          ..right,
          scopes: list.filter(right.scopes, list.contains(
            parent.right.scopes,
            _,
          )),
        )
      Ok(Authority(
        effective,
        agent,
        [hosts, ..parent.hosts],
        list.append(named, parent.agents),
        parent.depth + 1,
        parent.root,
      ))
    }
  }
}

fn executor_address(
  split: Split,
  work: delegation.Part,
  written: Option(String),
) -> Result(Nil, Refusal) {
  let lead = written_agent.pinned_address(split.lead_agent)
  let expected = written_agent.executor_address(work.agent, split.lead_agent)
  let actual = option.then(written, written_agent.pinned_address)
  bool.guard(
    !same_memory_scope(lead, expected)
      || !same_memory_scope(lead, actual)
      || { work.instructions != "" && actual != expected },
    Error(Denied),
    fn() { Ok(Nil) },
  )
}

/// Validate the completed attempt's exact pin, not the latest publication's
/// powers. The caller holds the session, split and publication fences. The pass
/// closes a call whose parts have all ended, and a continuation opens it again.
pub fn completed(
  context: Context,
  split: Split,
  part: delegation.Part,
  written: Option(String),
) -> Result(Int, Refusal) {
  use live <- result.try(
    split_guard.may_work(context, delegation.Split(..split, closed: False))
    |> result.replace_error(Unknown),
  )
  use <- bool.guard(!live, Error(Denied))
  use standing <- result.try(owner(context, part.session_id))
  use <- bool.guard(!split_scope.matches(split, standing.right), Error(Denied))
  use _ <- result.try(executor_address(split, part, written))
  use agent <- result.try(case written {
    None -> Ok(None)
    Some(version) ->
      live_agent(context, standing.right, version) |> result.map(Some)
  })
  use parent <- result.try(stored(context, split))
  use <- bool.guard(!permitted(agent, parent.agent), Error(Denied))
  Ok(parent.depth + 1)
}

fn permitted(agent: Option(Agent), parent: Option(Agent)) -> Bool {
  case parent, agent {
    None, _ -> True
    Some(_), None -> False
    Some(lead), Some(agent) -> within(agent, lead)
  }
}

/// Recovery has no engine token. The durable edge identifies the caller.
pub fn stored(context: Context, split: Split) -> Result(Authority, Refusal) {
  caller(context, split, set.new())
}

fn caller(
  context: Context,
  split: Split,
  visited: Set(String),
) -> Result(Authority, Refusal) {
  use standing <- result.try(owner(context, split.lead_session_id))
  use <- bool.guard(!split_scope.matches(split, standing.right), Error(Denied))
  let written = case split.lead_agent {
    "" -> None
    named -> Some(named)
  }
  use lead <- result.try(walk(
    context,
    standing,
    split.lead_turn_id,
    written,
    visited,
    True,
  ))
  case lead.agent {
    None -> Ok(lead)
    Some(agent) -> {
      use <- bool.guard(!agent_powers.may_split(agent), Error(Denied))
      use chosen <- result.try(
        written_agent.chosen(context, split.lead_session_id)
        |> result.map_error(refused),
      )
      use <- bool.guard(
        option.map(chosen, fn(pair) { pair.0 })
          != written_agent.pinned_address(split.lead_agent),
        Error(Denied),
      )
      Ok(lead)
    }
  }
}

/// A result can outlive its sender. Check access to the named agent without
/// replacing the pinned version with a newly published, possibly wider one.
pub fn result_allowed(
  context: Context,
  split: Split,
  part: delegation.Part,
) -> Result(Nil, Refusal) {
  use lead <- result.try(stored(context, split))
  use <- bool.guard(part.agent == "" && split.lead_agent == "", Ok(Nil))
  let caller = written_agent.pinned_address(split.lead_agent)
  let executor = written_agent.executor_address(part.agent, split.lead_agent)
  use <- bool.guard(!same_memory_scope(caller, executor), Error(Denied))
  use agent <- result.try(option.to_result(executor, Denied))
  written_agent.may_use(
    context,
    lead.right.person,
    lead.right.team,
    agent.scope <> "/" <> agent.name,
  )
  |> result.map_error(refused)
  |> result.replace(Nil)
}
