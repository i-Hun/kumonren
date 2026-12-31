//// Current limits of a command, at admission and again before a keyed GET.

import egress
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import hub/agent_chain
import hub/context.{type Context}
import hub/turn_access
import identity
import wisp

pub type Allowance {
  Allowance(
    hosts: Option(List(String)),
    image: Option(String),
    size: Option(String),
    /// Scope and name of the written agent and all its leads.
    agents: List(#(String, String)),
  )
}

pub type Unknown {
  Unknown
}

/// The team or company list, narrowed by the agent and all its leads. No list
/// means the launcher ceiling, never an exception to it.
pub fn current(
  context: Context,
  grant: identity.Grant,
  team: Option(String),
) -> Result(Allowance, Unknown) {
  use authority <- result.try(
    turn_access.authority(context, grant) |> result.replace_error(Unknown),
  )
  of_authority(context, authority, team)
}

/// `current` for a route that has just checked the authority of the turn.
pub fn of_authority(
  context: Context,
  authority: agent_chain.Authority,
  team: Option(String),
) -> Result(Allowance, Unknown) {
  let agent = authority.agent
  use hosts <- result.map(
    egress.allowed(context.database, team:, agents: authority.hosts)
    |> result.map_error(fn(failure) {
      wisp.log_error("hosts of a sandbox: " <> string.inspect(failure))
      Unknown
    }),
  )
  Allowance(
    hosts,
    option.then(agent, fn(agent) { agent.image }),
    option.then(agent, fn(agent) { agent.size }),
    list.map(authority.agents, fn(address) { #(address.scope, address.name) }),
  )
}

pub fn fields(allowed: Allowance) -> List(#(String, Json)) {
  option.values([
    option.map(allowed.hosts, fn(hosts) {
      #("hosts", json.array(hosts, json.string))
    }),
    option.map(allowed.image, fn(name) { #("image", json.string(name)) }),
    option.map(allowed.size, fn(name) { #("size", json.string(name)) }),
  ])
}
