//// Personal distribution MCP definitions are staged offline, never enabled.

import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/result
import hub/gateway
import mcp_hub
import people
import pog
import rights
import storage

pub type Server {
  Server(name: String, description: String, url: String, tools: List(Tool))
}

pub type Tool {
  Tool(name: String, description: String)
}

pub type Refusal {
  NotAllowed
  RightsUnavailable
  HiddenText
  Catalog(mcp_hub.DistributionRefusal)
  Unavailable
}

pub fn check(
  database: pog.Connection,
  person: String,
  server: Server,
  previous: Option(String),
) -> Result(Nil, Refusal) {
  use active <- result.try(
    people.is_active(people.postgres(database), person)
    |> result.replace_error(RightsUnavailable),
  )
  use <- bool.guard(!active, Error(NotAllowed))
  use _ <- result.try(
    rights.check(
      rights.postgres(database),
      person,
      rights.Publish,
      personal_scope(person),
    )
    |> result.map_error(right_refusal),
  )
  use server <- result.try(definition(server))
  mcp_hub.distribution.check(database, person, server, previous)
  |> result.map_error(Catalog)
}

pub fn stage(
  database: pog.Connection,
  person: String,
  server: Server,
  previous: Option(String),
) -> Result(String, Refusal) {
  use server <- result.try(definition(server))
  use transaction <- storage.transaction(database, on_failure: fn(_) {
    Unavailable
  })
  use active <- result.try(
    people.lock_active(transaction, person)
    |> result.replace_error(RightsUnavailable),
  )
  use <- bool.guard(!active, Error(NotAllowed))
  use _ <- result.try(
    rights.check_locked(
      transaction,
      person,
      rights.Publish,
      personal_scope(person),
    )
    |> result.map_error(right_refusal),
  )
  mcp_hub.distribution.stage(transaction, person, server, previous)
  |> result.map_error(Catalog)
}

pub fn message(refusal: Refusal) -> String {
  case refusal {
    NotAllowed -> "You may not publish MCP servers in this personal scope."
    RightsUnavailable ->
      "The right to publish personal MCP servers could not be checked."
    HiddenText -> "An MCP server or tool description contains hidden text."
    Catalog(refusal) -> mcp_hub.distribution.message(refusal)
    Unavailable -> "The MCP catalog could not be checked or changed."
  }
}

fn personal_scope(person: String) -> String {
  "personal/" <> person
}

pub fn definition_digest(server: Server) -> String {
  server |> catalog_definition |> mcp_hub.distribution.definition_digest
}

fn definition(server: Server) -> Result(mcp_hub.DistributionServer, Refusal) {
  use <- bool.guard(
    gateway.hides(server.description)
      || list.any(server.tools, fn(tool) { gateway.hides(tool.description) }),
    Error(HiddenText),
  )
  Ok(catalog_definition(server))
}

fn catalog_definition(server: Server) -> mcp_hub.DistributionServer {
  let tools =
    list.map(server.tools, fn(tool) { #(tool.name, tool.description) })
  mcp_hub.distribution.server(
    server.name,
    server.description,
    server.url,
    tools,
  )
}

fn right_refusal(refusal: rights.Refusal) -> Refusal {
  case refusal {
    rights.NotFound | rights.Denied | rights.Invalid(_) -> NotAllowed
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.TryAgain
    | rights.Failed(_) -> RightsUnavailable
  }
}
