//// Which agent may do a part (ADR-0080): never one that is wider than the
//// agent of the turn that splits.

import delegation
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/split_guard
import hub/written_agent
import identity
import skill_hub.{type Agent}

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
  let named = case wanted, lead_version {
    "", "" -> Error(Nil)
    // `scope/name:number` of the lead.
    "", version ->
      string.split_once(version, ":") |> result.map(fn(split) { split.0 })
    wanted, _ -> Ok(wanted)
  }
  case named {
    Error(Nil) -> None
    Ok(named) ->
      case list.reverse(string.split(named, "/")) {
        [name, first, ..rest] ->
          Some(#(string.join(list.reverse([first, ..rest]), "/"), name))
        _ -> None
      }
  }
}

/// Before anything is started. The agent of the lead itself is as wide as the
/// lead: its claim checks the version that answers.
pub fn check(
  context: Context,
  grant: identity.Grant,
  work: delegation.Work,
) -> Result(Nil, Stop) {
  use <- bool.guard(work.agent == "", Ok(Nil))
  use agent <- result.try(
    written_agent.usable(context, grant.session_id, work.agent)
    |> result.map_error(fn(stop) {
      case stop {
        written_agent.NotThere -> Refused(not_there)
        written_agent.Unknown -> Unknown
      }
    }),
  )
  case grant.written_agent {
    None -> Ok(Nil)
    Some(version) -> {
      use lead <- result.try(
        written_agent.version(context, version) |> result.replace_error(Unknown),
      )
      case within(agent, lead) {
        True -> Ok(Nil)
        False -> Error(Refused(wider))
      }
    }
  }
}

/// At the claim of a part: the version that answers there must still be within
/// the one that answers the lead, "" for no written agent.
pub fn still_within(
  context: Context,
  lead_version: String,
  answering: Option(Agent),
) -> Result(Bool, written_agent.Stop) {
  case lead_version, answering {
    "", _ -> Ok(True)
    _, None -> Ok(False)
    version, Some(agent) -> {
      use lead <- result.map(written_agent.version(context, version))
      within(agent, lead)
    }
  }
}

/// The hosts that the agent of the lead names, for the turn of a part, and
/// `None` for any other turn. Tools are compared before a part starts; hosts are
/// narrowed at every operation instead.
pub fn hosts_of_lead(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Result(Option(List(String)), Stop) {
  use split <- result.try(
    split_guard.part_of(context, session_id, turn_id)
    |> result.replace_error(Unknown),
  )
  case split {
    Some(split) if split.lead_agent != "" ->
      written_agent.version(context, split.lead_agent)
      |> result.map(fn(lead) { lead.hosts })
      |> result.replace_error(Unknown)
    Some(_) | None -> Ok(None)
  }
}

/// Every tool and skill of `executor` is one of `lead`. `server/*` covers every
/// tool of that server.
fn within(executor: Agent, lead: Agent) -> Bool {
  list.all(executor.tools, fn(tool) {
    list.contains(lead.tools, tool)
    || case string.split(tool, "/") {
      [server, _] -> list.contains(lead.tools, server <> "/*")
      _ -> False
    }
  })
  && list.all(executor.skills, list.contains(lead.skills, _))
}
