//// The file from which the gateway learns its servers.

import ffi
import gleam/erlang/process
import gleam/option.{None}
import gleam/string
import hub/mcp/gateway_file
import hub/mcp/settings.{Settings}
import hub/own_servers
import hub/support
import identity
import mcp_hub
import simplifile

fn with_file(run: fn(settings.Settings, identity.SigningKey) -> Nil) -> Nil {
  let directory = "/tmp/" <> support.fresh("gateway")
  let assert Ok(Nil) = simplifile.create_directory(directory)
  let assert Ok(key) = identity.signing_key(string.repeat("k", 32))
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  run(
    Settings(
      certificates: "/certificates",
      vault:,
      gateway_config: directory <> "/config.json",
      host: "gateway.example.test",
      gateway_url: "http://gateway:3000",
      callback: None,
      authorities: ffi.trust.system,
      own: own_servers.Policy([]),
    ),
    key,
  )
  let assert Ok(Nil) = simplifile.delete(directory)
  Nil
}

fn body(host: String) -> String {
  "{\"url\":\"http://"
  <> host
  <> "/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"d\",\"tools\":[{\"name\":\"find\",\"description\":\"d\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}]}"
}

pub fn the_file_follows_the_catalog_test() -> Nil {
  use database <- support.with_database
  use settings, key <- with_file
  let catalog = mcp_hub.catalog(database)
  let keys = mcp_hub.keys(database, settings.vault, mcp_hub.ask_provider)
  let pass = fn(catalog) {
    gateway_file.pass(settings, key, catalog, keys, fn(_) { Nil })
  }
  let read = fn() {
    let assert Ok(content) = simplifile.read(settings.gateway_config)
    content
  }
  let name = support.fresh("crm")
  let publish = fn(host) {
    let assert Ok(_) =
      mcp_hub.publish_server(catalog, "company", name, body(host), "ada")
    Nil
  }
  let host = support.fresh("one")
  publish(host)
  assert pass(catalog) == Ok(Nil)
  let first = read()
  assert string.contains(first, "\"host\":\"" <> host <> ":80\"")
  assert string.contains(first, "\"host\":\"gateway.example.test:4443\"")
  assert string.contains(first, "\"key\":\"/certificates/tls.key\"")
  assert string.contains(first, "\"issuer\":\"kumonren\"")
  // Somebody else changed the file.
  let assert Ok(Nil) = simplifile.write("{}", to: settings.gateway_config)
  assert pass(catalog) == Ok(Nil)
  assert string.contains(read(), host)
  let moved = support.fresh("two")
  publish(moved)
  assert pass(catalog) == Ok(Nil)
  assert string.contains(read(), "\"host\":\"" <> moved <> ":80\"")
  assert !string.contains(read(), host)
  // An empty file would take the servers away from everybody.
  let assert Error(_) = {
    use nowhere <- support.nowhere
    pass(mcp_hub.catalog(nowhere))
  }
  assert string.contains(read(), moved)
  assert simplifile.is_file(settings.gateway_config <> ".next") == Ok(False)
  let assert Ok(Nil) =
    mcp_hub.switch_server(catalog, "company", name, mcp_hub.off, "ada")
  assert pass(catalog) == Ok(Nil)
  assert !string.contains(read(), moved)
}

pub fn the_first_pass_is_over_when_the_hub_has_started_test() -> Nil {
  let passes = process.new_subject()
  let assert Ok(full) =
    gateway_file.start(
      fn(_) {
        process.send(passes, Nil)
        Error(gateway_file.NotWritten("config.json", simplifile.Enospc))
      },
      period_ms: 10,
    )
  assert process.receive(passes, 0) == Ok(Nil)
  // An error or a crash does not end the passes.
  assert process.receive(passes, 1000) == Ok(Nil)
  let crashes = process.new_subject()
  let assert Ok(broken) =
    gateway_file.start(
      fn(_) {
        process.send(crashes, None)
        panic as "a broken connection"
      },
      period_ms: 10,
    )
  assert process.receive(crashes, 0) == Ok(None)
  assert process.receive(crashes, 1000) == Ok(None)
  // Another pass every 10 ms would fill the log of the tests after this one.
  stop(full.pid)
  stop(broken.pid)
}

fn stop(pid: process.Pid) -> Nil {
  process.unlink(pid)
  process.kill(pid)
}
