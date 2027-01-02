//// What an agent that people wrote lets a turn use: only what it names. The
//// agent that everybody has gets everything that is offered.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/shared_grant
import identity
import skill_hub.{type Agent}

/// The tool that is a place for files and commands.
pub const sandbox = "sandbox"

pub const ask_agent = "ask_agent"

/// The card tool by which the agent says that it cannot finish.
pub const card_blocked = "card_blocked"

pub const split_task = "split_task"

pub const message_helper = "message_helper"

/// Controlling background parts belongs to split_task, not a separate power
/// that an agent can name in AGENT.md.
pub const control_executor = "control_executor"

/// A preference can take away a named tool, never add one.
pub fn may_ask(agent: Agent) -> Bool {
  agent.delegation != skill_hub.disabled
  && list.contains(agent.tools, ask_agent)
}

pub fn may_split(agent: Agent) -> Bool {
  agent.delegation != skill_hub.disabled
  && list.contains(agent.tools, split_task)
}

/// Those of the `offered` tools of the hub that a turn gets. Those for MCP
/// servers come together, and `mcp_hub` shows only what the agent names.
pub fn granted(
  agent: Option(Agent),
  offered: List(String),
  for_servers for_servers: fn(String) -> Bool,
) -> List(String) {
  case agent {
    None -> offered
    Some(agent) -> {
      let servers = list.any(agent.tools, string.contains(_, "/"))
      let kept =
        list.filter(offered, fn(tool) {
          case for_servers(tool) {
            True -> servers
            // Any agent that runs a card may say that it cannot finish it.
            False if tool == card_blocked -> True
            False if tool == ask_agent -> may_ask(agent)
            False if tool == split_task || tool == control_executor ->
              may_split(agent)
            False -> list.contains(agent.tools, tool)
          }
        })
      case list.contains(agent.tools, sandbox) {
        True -> [sandbox, ..kept]
        False -> kept
      }
    }
  }
}

/// Whether the turn may use its sandbox.
pub fn has_sandbox(grant: identity.Grant) -> Bool {
  grant.agent != shared_grant.agent
  && { grant.written_agent == None || list.contains(grant.tools, sandbox) }
}

pub fn names_skill(agent: Option(Agent)) -> fn(String, String) -> Bool {
  fn(scope, name) {
    case agent {
      None -> True
      Some(agent) -> list.contains(agent.skills, scope <> "/" <> name)
    }
  }
}
