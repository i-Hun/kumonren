//// How an administrator signs in at the provider of a server that is not in the
//// catalog yet, to read its tools (ADR-0108). Kumonren keeps nothing of it: what
//// it needs on the way stays in the browser that began, and the key that the
//// provider gives is used once.

import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type SignIn}
import mcp_hub/discover_sign_in/handler as discover
import mcp_hub/ports
import mcp_hub/sign_in

/// What the browser keeps until it is back.
type Pending {
  Pending(
    server: String,
    url: String,
    person: String,
    sign_in: SignIn,
    issuer: String,
    names_itself: Bool,
    attempt: String,
  )
}

/// What to keep in the browser, and where it goes.
pub type Begun {
  Begun(keep: String, address: String)
}

/// A way back that is of what was kept.
pub type Way {
  Way(
    /// Another provider answers than the one that was asked.
    other_provider: Bool,
  )
}

/// Why the sign-in cannot go on, for the administrator.
pub type Failure {
  Failure(why: String)
}

/// What the sign-in gave: the header that reads the tools, once, and the `key` of
/// the text that offers them.
pub type Read {
  Read(server: String, url: String, header: #(String, String), key: Json)
}

pub type Operations {
  Operations(
    /// Finds the provider of the server at `url` and registers Kumonren there.
    /// Server, address, person, and where the provider sends the browser back.
    begin: fn(ports.Keys, String, String, String, String) ->
      Result(Begun, Failure),
    /// What was kept, the server of the callback, the person, then `state` and
    /// `iss` of the way back. `None` when the way back belongs to something
    /// else, such as the connection of a person.
    returned: fn(String, String, String, String, Option(String)) -> Option(Way),
    /// Trades the code for the key: what was kept, the person, the address of the
    /// callback before the name of a server, and the code.
    finish: fn(ports.Keys, String, String, String, String) ->
      Result(Read, Failure),
  )
}

pub const operations = Operations(begin:, returned:, finish:)

fn begin(
  keys: ports.Keys,
  server: String,
  url: String,
  person: String,
  redirect_uri: String,
) -> Result(Begun, Failure) {
  use found <- result.map(
    discover.handle(keys.web, discover.Command(url:, redirect_uri:))
    |> result.map_error(fn(problem) {
      Failure(discover.problem_to_string(problem))
    }),
  )
  let discover.Found(sign_in: provider, issuer:, names_itself:) = found
  let attempt = sign_in.new()
  let address =
    sign_in.address(attempt, server, person, url, provider, redirect_uri)
  let pending =
    Pending(
      server:,
      url:,
      person:,
      sign_in: provider,
      issuer:,
      names_itself:,
      attempt: sign_in.to_text(attempt),
    )
  Begun(keep: to_text(pending), address:)
}

fn returned(
  kept: String,
  server: String,
  person: String,
  state: String,
  iss: Option(String),
) -> Option(Way) {
  use pending <- option.then(option.from_result(from_text(kept)))
  let expected =
    sign_in.state(
      sign_in.from_text(pending.attempt),
      server,
      person,
      pending.url,
      pending.sign_in,
    )
  let ours =
    pending.server == server
    && pending.person == person
    && crypto.secure_compare(<<state:utf8>>, <<expected:utf8>>)
  use <- bool.guard(!ours, None)
  let other_provider = case iss {
    Some(iss) -> iss != pending.issuer
    None -> pending.names_itself
  }
  Some(Way(other_provider:))
}

fn finish(
  keys: ports.Keys,
  kept: String,
  person: String,
  callback: String,
  code: String,
) -> Result(Read, Failure) {
  use pending <- result.try(
    from_text(kept) |> result.replace_error(Failure("the sign-in is over")),
  )
  use <- bool.guard(
    pending.person != person,
    Error(Failure("the sign-in is over")),
  )
  let Pending(server:, url:, sign_in: provider, attempt:, ..) = pending
  use #(grant, _) <- result.map(
    sign_in.exchange(
      keys.ask,
      sign_in.from_text(attempt),
      provider,
      url,
      callback <> server,
      code,
      None,
    )
    |> result.map_error(fn(error) {
      Failure(case error {
        ports.GrantOver -> "the provider did not take the sign-in"
        ports.ProviderSilent -> "the provider did not answer"
        ports.ProviderBroken(detail:) -> "the provider answered: " <> detail
      })
    }),
  )
  let catalog.SignIn(
    authorization_endpoint:,
    token_endpoint:,
    client_id:,
    scope:,
    ..,
  ) = provider
  let key =
    json.object([
      #("authorization_endpoint", json.string(authorization_endpoint)),
      #("token_endpoint", json.string(token_endpoint)),
      #("client_id", json.string(client_id)),
      #("scope", json.string(scope)),
    ])
  Read(
    server:,
    url:,
    header: #("authorization", "Bearer " <> grant.access),
    key:,
  )
}

fn to_text(pending: Pending) -> String {
  let catalog.SignIn(
    authorization_endpoint:,
    token_endpoint:,
    client_id:,
    scope:,
    ..,
  ) = pending.sign_in
  json.object([
    #("server", json.string(pending.server)),
    #("url", json.string(pending.url)),
    #("person", json.string(pending.person)),
    #("authorization_endpoint", json.string(authorization_endpoint)),
    #("token_endpoint", json.string(token_endpoint)),
    #("client_id", json.string(client_id)),
    #("scope", json.string(scope)),
    #("issuer", json.string(pending.issuer)),
    #("names_itself", json.bool(pending.names_itself)),
    #("attempt", json.string(pending.attempt)),
  ])
  |> json.to_string
}

fn from_text(text: String) -> Result(Pending, json.DecodeError) {
  json.parse(text, {
    use server <- decode.field("server", decode.string)
    use url <- decode.field("url", decode.string)
    use person <- decode.field("person", decode.string)
    use authorization_endpoint <- decode.field(
      "authorization_endpoint",
      decode.string,
    )
    use token_endpoint <- decode.field("token_endpoint", decode.string)
    use client_id <- decode.field("client_id", decode.string)
    use scope <- decode.field("scope", decode.string)
    use issuer <- decode.field("issuer", decode.string)
    use names_itself <- decode.field("names_itself", decode.bool)
    use attempt <- decode.field("attempt", decode.string)
    decode.success(Pending(
      server:,
      url:,
      person:,
      sign_in: catalog.SignIn(
        authorization_endpoint:,
        token_endpoint:,
        client_id:,
        scope:,
        at_sign_in: True,
      ),
      issuer:,
      names_itself:,
      attempt:,
    ))
  })
}
