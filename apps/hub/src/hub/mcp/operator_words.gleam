//// Catalog publication and refusals as reported to the operator.

import gleam/string
import mcp_hub

pub fn publication(server: String, published: mcp_hub.Published) -> String {
  case published {
    mcp_hub.Published(version:) ->
      server <> " has version " <> string.inspect(version) <> "."
    mcp_hub.Unchanged(version:) ->
      server
      <> " has this text already, as version "
      <> string.inspect(version)
      <> "."
  }
}

pub fn catalog_refusal(refusal: mcp_hub.CatalogRefusal) -> String {
  case refusal {
    mcp_hub.BadServerName ->
      "a name has up to 63 lowercase letters, digits and inner hyphens"
    mcp_hub.BadServer(problem:) -> problem
    mcp_hub.ServerNameTaken -> "a server of another scope has this name"
    mcp_hub.NoSuchServer | mcp_hub.NoSuchTool ->
      "this scope has no such server, or it is off"
    mcp_hub.BadHeader -> "this header cannot carry a key"
    mcp_hub.BadKey -> "a key has visible ASCII characters, up to 8 KB"
    mcp_hub.PersonalKeys ->
      "each person gives this server a key of their own. Only the secret of the client is kept, as client_secret"
    mcp_hub.NotConnected(_) ->
      "each person gives this server a key of their own"
    mcp_hub.CatalogUnavailable -> "the database does not answer"
    mcp_hub.CatalogBroken(detail:) -> detail
    mcp_hub.SecretStoreUnavailable -> "the secret store does not answer"
  }
}
