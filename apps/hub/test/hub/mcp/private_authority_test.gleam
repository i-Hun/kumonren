//// A server whose certificate a private authority has signed. Both authorities
//// and the certificate are made for one test, the server has real TLS.

import exception
import ffi
import gleam/bit_array
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company
import hub/context.{type Context, Context, McpTools}
import hub/mcp/gateway_file
import hub/mcp/operator
import hub/mcp/settings.{Settings}
import hub/own_servers
import hub/support
import identity
import mcp_hub
import mist
import shellout
import simplifile

const refused = "the certificate of the server is not valid"

pub fn a_server_of_a_named_authority_is_read_test() -> Nil {
  use directory <- with_certificates
  use nowhere <- support.nowhere
  let port = serve(directory)
  let read = fn(host, authorities) {
    let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
    operator.run(
      nowhere,
      fn() { Ok(vault) },
      fn() { settings.authorities(env(authorities)) },
      operator.Airflows(sign_in: fn(_) { None }, resealed: fn(token) { token }),
      operator.ReadServer(address(host, port), None),
    )
  }
  let reason = fn(answer) {
    let assert Error(failure) = answer
    operator.failure_to_string(failure)
  }
  assert string.contains(reason(read("localhost", "")), refused)
  let assert Ok(text) = read("localhost", directory <> "/ca.crt")
  assert string.contains(text, "\"name\":\"find\"")
  // The check of the certificate stays: another authority or another name is no.
  let stranger = directory <> "/stranger.crt"
  assert string.contains(reason(read("localhost", stranger)), refused)
  let ours = directory <> "/ca.crt"
  assert string.contains(reason(read("127.0.0.1", ours)), refused)
  assert reason(read("localhost", directory <> "/none.crt"))
    == "KUMONREN_MCP_AUTHORITIES is not a file with readable certificates in PEM"
}

/// The provider at which people sign in for a server is often the company's too.
pub fn a_provider_of_a_named_authority_is_asked_test() -> Nil {
  use directory <- with_certificates
  use nowhere <- support.nowhere
  let url = address("localhost", serve(directory))
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(nowhere, vault, mcp_hub.ask_provider)
  let assert Error(_) = keys.ask(url, [])
  let assert Error(_) = keys.web(url, None)
  let assert Ok(ours) = settings.authorities(env(directory <> "/ca.crt"))
  let keys = mcp_hub.trusting(keys, ours)
  let assert Ok(_) = keys.ask(url, [])
  let assert Ok(#(200, _, _)) = keys.web(url, None)
  Nil
}

pub fn a_bundle_with_anything_unreadable_is_refused_test() -> Nil {
  use directory <- with_certificates
  let read = fn(name) { settings.authorities(env(directory <> "/" <> name)) }
  let assert Ok(ca) = simplifile.read(directory <> "/ca.crt")
  let assert Ok(stranger) = simplifile.read(directory <> "/stranger.crt")
  let assert Ok(key) = simplifile.read(directory <> "/ca.key")
  let put = fn(name, text) {
    let assert Ok(Nil) = simplifile.write(text, to: directory <> "/" <> name)
    Nil
  }
  put("both", "Our authorities\n" <> ca <> "\n" <> stranger)
  let assert Ok(both) = read("both")
  assert !ffi.trust.adds_none(both)
  let broken = [
    #("empty", ""),
    #("text", "no certificate"),
    #("with-key", ca <> key),
    #("cut", ca <> string.drop_end(stranger, 60)),
    #("changed", string.replace(ca, "MII", "AAA")),
  ]
  list.each(broken, fn(file) {
    put(file.0, file.1)
    assert read(file.0) == Error(company.Invalid("KUMONREN_MCP_AUTHORITIES"))
  })
  let assert Error(_) = read("absent")
  // Compose passes an empty value when nothing is set.
  assert settings.authorities(env("")) == Ok(ffi.trust.system)
}

/// The gateway takes a root file in place of the authorities of its system.
pub fn the_gateway_gets_the_authorities_of_the_hub_test() -> Nil {
  use directory <- with_certificates
  use database <- support.with_database
  let assert Ok(authorities) = settings.authorities(env(directory <> "/ca.crt"))
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let config = directory <> "/config.json"
  let named =
    Settings(
      certificates: "/certificates",
      vault:,
      gateway_config: config,
      host: "hub",
      gateway_url: "http://gateway:3000",
      callback: None,
      authorities:,
      own: own_servers.Policy([]),
    )
  let assert Ok(key) = identity.signing_key(string.repeat("k", 32))
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh("private")
  let assert Ok(_) =
    mcp_hub.publish_server(
      catalog,
      "company",
      name,
      "{\"url\":\"https://mcp.example.test/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"d\",\"tools\":[{\"name\":\"find\",\"description\":\"d\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}]}",
      "ada",
    )
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      mcp_hub.switch_server(catalog, "company", name, mcp_hub.off, "ada")
    Nil
  })
  let keys = mcp_hub.keys(database, vault, mcp_hub.ask_provider)
  let pass = fn(settings) {
    assert gateway_file.pass(settings, key, catalog, keys, fn(_) { Nil })
      == Ok(Nil)
    let assert Ok(text) = simplifile.read(config)
    let roots = {
      use name <- decode.field("name", decode.string)
      use root <- decode.then(decode.optionally_at(
        ["policies", "backendTLS", "root"],
        "",
        decode.string,
      ))
      decode.success(#(name, root))
    }
    let assert Ok(backends) =
      json.parse(text, decode.at(["backends"], decode.list(roots)))
    let assert Ok(ours) =
      list.find(backends, fn(backend) { string.starts_with(backend.0, name) })
    ours.1
  }
  let file = config <> ".authorities.pem"
  assert pass(named) == file
  let assert Ok(ca) = simplifile.read(directory <> "/ca.crt")
  let assert Ok(bundle) = simplifile.read(file)
  assert string.starts_with(bundle, string.trim(ca))
  // The ones of the system are there too: public servers go on working.
  assert list.length(string.split(bundle, "-----BEGIN CERTIFICATE-----")) > 10
  // A new authority after a restart is in the same file.
  let assert Ok(other) = settings.authorities(env(directory <> "/stranger.crt"))
  let assert Ok(stranger) = simplifile.read(directory <> "/stranger.crt")
  assert pass(Settings(..named, authorities: other)) == file
  let assert Ok(bundle) = simplifile.read(file)
  assert string.starts_with(bundle, string.trim(stranger))
  assert pass(Settings(..named, authorities: ffi.trust.system)) == ""
}

fn env(authorities: String) -> fn(String) -> option.Option(String) {
  fn(name) {
    case name {
      "KUMONREN_MCP_AUTHORITIES" -> Some(authorities)
      _ -> None
    }
  }
}

pub fn address(host: String, port: Int) -> String {
  "https://" <> host <> ":" <> int.to_string(port) <> "/mcp"
}

/// The same hub, which trusts the authority made in `directory`.
pub fn trusting(context: Context, directory: String) -> Context {
  let assert Some(mcp) = context.mcp
  let assert Ok(authorities) = settings.authorities(env(directory <> "/ca.crt"))
  Context(..context, mcp: Some(McpTools(..mcp, authorities:)))
}

pub fn serve(directory: String) -> Int {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(received) = mist.read_body(received, 100_000)
      let assert Ok(body) = bit_array.to_string(received.body)
      let #(status, reply) = case string.contains(body, "tools/list") {
        True -> #(
          200,
          "{\"result\":{\"resultType\":\"complete\",\"tools\":[{\"name\":\"find\",\"description\":\"Finds\",\"inputSchema\":{\"type\":\"object\"}}]}}",
        )
        False -> #(200, "{}")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.with_tls(
      certfile: directory <> "/server.crt",
      keyfile: directory <> "/server.key",
    )
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  number
}

/// `ca` has signed `server`, which is for `localhost`. `stranger` has signed
/// nothing.
pub fn with_certificates(run: fn(String) -> Nil) -> Nil {
  let assert Ok(path) = shellout.command("mktemp", ["-d"], in: ".", opt: [])
  let directory = string.trim(path)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = simplifile.delete(directory)
    Nil
  })
  let authority = ["-addext", "basicConstraints=critical,CA:TRUE"]
  certificate(directory, "ca", authority)
  certificate(directory, "stranger", authority)
  certificate(directory, "server", [
    "-CA", "ca.crt", "-CAkey", "ca.key", "-addext",
    "subjectAltName=DNS:localhost", "-addext",
    "basicConstraints=critical,CA:FALSE",
  ])
  run(directory)
}

fn certificate(directory: String, name: String, options: List(String)) -> Nil {
  let assert Ok(_) =
    shellout.command(
      run: "openssl",
      with: [
        "req",
        "-x509",
        "-newkey",
        "ec",
        "-pkeyopt",
        "ec_paramgen_curve:prime256v1",
        "-nodes",
        "-days",
        "1",
        "-subj",
        "/CN=" <> name,
        "-keyout",
        name <> ".key",
        "-out",
        name <> ".crt",
        ..options
      ],
      in: directory,
      opt: [],
    )
  Nil
}
