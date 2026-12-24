//// Slice: ends the sign-in of a person at the provider of a server, and keeps what
//// the provider gave as the key of this person.

import gleam/bool
import gleam/crypto
import gleam/option
import gleam/result
import mcp_hub/offered
import mcp_hub/ports
import mcp_hub/sign_in.{type Attempt}
import mcp_hub/vault

pub type Command {
  /// `state` and `code` are what the browser brought back.
  Command(
    scopes: List(String),
    person: String,
    redirect_uri: String,
    attempt: Attempt,
    state: String,
    code: String,
  )
}

pub type Refusal {
  /// Begun by somebody else, or the server has changed or is gone since.
  NotYours
  Provider(ports.ProviderError)
  NotSealed
  Store(ports.StoreError)
}

pub fn handle(
  store: ports.Catalog,
  keys: ports.Keys,
  command: Command,
) -> Result(Nil, Refusal) {
  let Command(scopes:, person:, redirect_uri:, attempt:, state:, code:) =
    command
  let name = sign_in.server(attempt)
  use found <- result.try(
    offered.with_sign_in(store, scopes, name) |> result.map_error(Store),
  )
  use #(entry, server, provider) <- result.try(option.to_result(found, NotYours))
  let expected = sign_in.state(attempt, person, server.url, provider)
  use <- bool.guard(
    !crypto.secure_compare(<<state:utf8>>, <<expected:utf8>>),
    Error(NotYours),
  )
  use #(grant, seconds) <- result.try(
    sign_in.exchange(
      keys.ask,
      attempt,
      provider,
      server.url,
      redirect_uri,
      code,
    )
    |> result.map_error(Provider),
  )
  use sealed <- result.try(
    vault.seal(
      keys.vault,
      name,
      vault.Person(person),
      vault.personal_header,
      server.url,
      sign_in.grant_to_text(grant),
    )
    |> result.replace_error(NotSealed),
  )
  keys.keep(sealed, seconds, entry, person) |> result.map_error(Store)
}
