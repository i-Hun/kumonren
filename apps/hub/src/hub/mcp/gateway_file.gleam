//// Keeps the configuration file of the gateway in step with the catalog. The
//// gateway reads the file again when it changes.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/guard
import hub/mcp/settings.{type Settings} as mcp_settings
import identity
import mcp_hub
import simplifile
import wisp

/// So long a call to a server that has just moved gets a no.
const every_ms = 2000

/// Why a pass left the last file in place.
pub type PassError {
  CatalogNotRead(mcp_hub.CatalogRefusal)
  /// The authorities of the system cannot be read.
  AuthoritiesNotRead
  GatewayRefused(mcp_hub.GatewayConfigRefusal)
  NotWritten(path: String, reason: simplifile.FileError)
}

fn pass_error_to_string(error: PassError) -> String {
  case error {
    CatalogNotRead(refusal) -> "catalog: " <> string.inspect(refusal)
    AuthoritiesNotRead -> "the authorities of the system cannot be read"
    GatewayRefused(refusal) -> mcp_hub.gateway_config_refusal_to_string(refusal)
    NotWritten(path:, reason:) ->
      path <> ": " <> simplifile.describe_error(reason)
  }
}

/// Looks at the catalog every two seconds.
pub fn supervised(
  settings: Settings,
  key: identity.SigningKey,
  catalog: mcp_hub.Catalog,
  keys: mcp_hub.Keys,
) -> supervision.ChildSpecification(Nil) {
  use <- supervision.worker
  start(
    fn(report) { pass(settings, key, catalog, keys, report) },
    period_ms: every_ms,
  )
}

/// The first pass is over when this returns.
pub fn start(
  pass: fn(fn(String) -> Nil) -> Result(Nil, PassError),
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(10_000, fn(tick: Subject(Nil)) {
    let problems = step(pass, [])
    process.send_after(tick, period_ms, Nil)
    actor.initialised(#(tick, problems)) |> Ok
  })
  |> actor.on_message(fn(state, _) {
    let #(tick, problems) = state
    let problems = step(pass, problems)
    process.send_after(tick, period_ms, Nil)
    actor.continue(#(tick, problems))
  })
  |> actor.start
}

/// Logs what is wrong once, not on every pass. Returns it for the next one.
fn step(
  pass: fn(fn(String) -> Nil) -> Result(Nil, PassError),
  known: List(String),
) -> List(String) {
  let found = process.new_subject()
  guard.run("the gateway configuration was not checked", fn() {
    case pass(process.send(found, _)) {
      Ok(Nil) -> Nil
      Error(error) -> process.send(found, pass_error_to_string(error))
    }
  })
  let problems = received(found, []) |> list.unique
  list.filter(problems, fn(problem) { !list.contains(known, problem) })
  |> list.each(fn(problem) { wisp.log_error("mcp gateway: " <> problem) })
  problems
}

fn received(found: Subject(String), seen: List(String)) -> List(String) {
  case process.receive(found, 0) {
    Ok(problem) -> received(found, [problem, ..seen])
    Error(Nil) -> list.reverse(seen)
  }
}

/// Writes the file when it should say something else. When the catalog does not
/// answer, the last one stays.
pub fn pass(
  settings: Settings,
  key: identity.SigningKey,
  catalog: mcp_hub.Catalog,
  keys: mcp_hub.Keys,
  report: fn(String) -> Nil,
) -> Result(Nil, PassError) {
  use servers <- result.try(
    mcp_hub.gateway_routes(catalog, keys, report)
    |> result.map_error(CatalogNotRead),
  )
  use server_authorities <- result.try(authorities(settings))
  let file = fn(name) { settings.certificates <> "/" <> name }
  use content <- result.try(
    mcp_hub.gateway_config(
      port: mcp_settings.gateway_port,
      hub: settings.host <> ":" <> int.to_string(mcp_settings.decision_port),
      hub_name: settings.host,
      authority: file("ca.crt"),
      certificate: file("tls.crt"),
      key: file("tls.key"),
      public_keys: identity.public_keys(key),
      issuer: identity.issuer,
      audience: identity.audience,
      server_authorities:,
      servers:,
    )
    |> result.map_error(GatewayRefused),
  )
  keep(settings.gateway_config, content)
}

/// With a root file the gateway trusts nobody else, so the file has the
/// authorities of the system too. It stands beside the configuration, which both
/// see under one path, and the gateway reads it again when it changes.
fn authorities(settings: Settings) -> Result(Option(String), PassError) {
  use <- bool.guard(ffi.trust.adds_none(settings.authorities), Ok(None))
  use content <- result.try(
    ffi.trust.to_pem(settings.authorities)
    |> result.replace_error(AuthoritiesNotRead),
  )
  let path = settings.gateway_config <> ".authorities.pem"
  keep(path, content) |> result.replace(Some(path))
}

fn keep(path: String, content: String) -> Result(Nil, PassError) {
  case simplifile.read(path) {
    Ok(present) if present == content -> Ok(Nil)
    _ -> replace(path, content)
  }
}

/// The gateway sees the old file or the new one, never a half.
fn replace(path: String, content: String) -> Result(Nil, PassError) {
  // The two hubs of Compose share the directory, and each writes a file of its own.
  let own = crypto.strong_random_bytes(4) |> bit_array.base16_encode
  let next = path <> "." <> own <> ".next"
  {
    use _ <- result.try(simplifile.write(to: next, contents: content))
    simplifile.rename(at: next, to: path)
  }
  |> result.map_error(NotWritten(path, _))
}
