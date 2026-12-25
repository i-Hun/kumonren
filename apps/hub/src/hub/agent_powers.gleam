//// What an agent that people wrote lets a turn use: only what it names. The
//// agent that everybody has gets everything that is offered.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import identity
import skill_hub.{type Agent}

/// The tool that is a place for files and commands.
pub const sandbox = "sandbox"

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
  grant.written_agent == None || list.contains(grant.tools, sandbox)
}

pub fn names_skill(agent: Option(Agent)) -> fn(String, String) -> Bool {
  fn(scope, name) {
    case agent {
      None -> True
      Some(agent) -> list.contains(agent.skills, scope <> "/" <> name)
    }
  }
}
