//// Airflow 2 and 3 as MCP servers in which each person works as themselves
//// (ADR-0082). Nobody changes Airflow: its proxy sends one path to the hub, so
//// the browser brings the cookies of whoever signed in there, and the calls go
//// through the API of Airflow with them.

import airflow/api
import airflow/router.{type Context, Context}
import airflow/session
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/time/timestamp
import gleam/uri
import wisp.{type Request, type Response}

/// Of the API of Airflow.
pub type Version =
  api.Version

pub const two = api.Two

pub const three = api.Three

/// One Airflow of the company. Its addresses have no slash at the end.
pub type Installation {
  Installation(
    /// The name of the MCP server in the catalog of the hub.
    name: String,
    version: Version,
    /// Where the hub reaches it. No person sees this address.
    url: String,
    /// Where people open it.
    public_url: String,
    /// Where it begins a sign-in, after `public_url`.
    login_path: String,
  )
}

/// What the hub serves for all of them.
pub opaque type Servers {
  Servers(List(#(Installation, Context)))
}

/// `callback` is the address where a person comes back to the hub, before the
/// name of the server. `secret` seals the sessions that the hub keeps: another one
/// ends them all.
pub fn servers(
  installations: List(Installation),
  callback callback: String,
  secret secret: String,
) -> Servers {
  Servers({
    use installation <- list.map(installations)
    let Installation(name:, version:, url:, public_url:, login_path:) =
      installation
    let context =
      Context(
        name:,
        site: api.Site(version:, url:),
        send: api.over_http,
        sealer: session.sealer(secret, name),
        now: unix_seconds,
        base_path: uri.parse(public_url)
          |> result.map(fn(address) { address.path })
          |> result.unwrap(""),
        login_path:,
        return_to: callback <> name,
      )
    #(installation, context)
  })
}

/// While the secret is being changed: what `previous` has sealed opens too.
pub fn accepting(servers: Servers, previous: String) -> Servers {
  let Servers(servers) = servers
  Servers({
    use #(installation, context) <- list.map(servers)
    let sealer = session.accepting(context.sealer, previous, installation.name)
    #(installation, Context(..context, sealer:))
  })
}

/// A token that the previous secret has sealed, sealed with the one of now, with
/// the same end. Any other text comes back as it is.
pub fn resealed(servers: Servers, token: String) -> String {
  let Servers(servers) = servers
  list.find_map(servers, fn(server) {
    session.resealed({ server.1 }.sealer, token) |> option.to_result(Nil)
  })
  |> result.unwrap(token)
}

/// Answers 404 to all but its own paths: `/airflow/NAME/mcp` for the gateway, and
/// `/kumonren/NAME/authorize` and `/kumonren/NAME/token` after the path at which
/// people open that Airflow.
pub fn handle(request: Request, servers: Servers) -> Response {
  let Servers(servers) = servers
  router.handle(request, list.map(servers, fn(server) { server.1 }))
}

/// How each person signs in at the MCP server with this address, for its text in
/// the catalog, or none when it is not one of these.
pub fn sign_in(servers: Servers, url: String) -> Option(Json) {
  let Servers(servers) = servers
  let path =
    uri.parse(url)
    |> result.map(fn(address) { uri.path_segments(address.path) })
    |> result.unwrap([])
  list.find(servers, fn(server) { router.mcp_path({ server.0 }.name) == path })
  |> option.from_result
  |> option.map(fn(server) {
    let Installation(name:, public_url:, ..) = server.0
    let ours = fn(page) {
      json.string(public_url <> "/kumonren/" <> name <> "/" <> page)
    }
    json.object([
      #("authorization_endpoint", ours("authorize")),
      #("token_endpoint", ours("token")),
      #("client_id", json.string(router.client)),
      #("scope", json.string("")),
    ])
  })
}

fn unix_seconds() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}
