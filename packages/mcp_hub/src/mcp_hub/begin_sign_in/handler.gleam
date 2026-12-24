//// Slice: begins the sign-in of a person at the provider of a server.

import gleam/option.{type Option}
import gleam/result
import mcp_hub/offered
import mcp_hub/ports
import mcp_hub/sign_in.{type Attempt}

pub type Command {
  /// `scopes` are those whose servers the person may use.
  Command(
    scopes: List(String),
    server: String,
    person: String,
    /// Another one for each server: a provider could else pass the browser on to
    /// the provider of another server, and would get its code from us.
    redirect_uri: String,
  )
}

/// The attempt, for a cookie of the browser, and the address where it goes on.
/// Nothing when no server with personal keys has this name for the person.
pub fn handle(
  store: ports.Catalog,
  command: Command,
) -> Result(Option(#(Attempt, String)), ports.StoreError) {
  let Command(scopes:, server: name, person:, redirect_uri:) = command
  use found <- result.map(offered.with_sign_in(store, scopes, name))
  use #(_, server, provider) <- option.map(found)
  let attempt = sign_in.new()
  let address =
    sign_in.address(attempt, name, person, server.url, provider, redirect_uri)
  #(attempt, address)
}
