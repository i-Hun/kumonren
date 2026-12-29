//// The decision channel on a real port: only a gateway with a certificate of
//// our authority gets an answer.

import ffi
import gleam/erlang/process
import gleam/int
import gleam/option.{type Option, None}
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/string
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/certificates
import mcp_hub/ports
import protobuf
import shellout

const port = 24_173

const check_request = "/agentgateway.dev.ext_mcp.ExtMcp/CheckRequest"

fn channel(
  files: String,
  caller: fn(String) ->
    Result(#(String, List(String), Option(List(String))), mcp_hub.CallerRefusal),
) -> ChildSpecification(Nil) {
  mcp_hub.decision_channel(
    catalog_support.store(),
    catalog_support.keys("https://crm.example/mcp"),
    bind: "127.0.0.1",
    port:,
    authority: files <> "/ca.crt",
    certificate: files <> "/hub.crt",
    key: files <> "/hub.key",
    caller:,
    approve: fn(_, _, _, _, _) { Ok(ports.NotApproved) },
    report: fn(_) { Nil },
  )
}

/// Starts the channel, and gives the subject that gets the token of each
/// question. The gateway of `name` asks through the function.
fn started(
  files: String,
  test_: fn(
    process.Subject(String),
    fn(String) -> Result(BitArray, ffi.Failure),
  ) -> a,
) -> a {
  let seen = process.new_subject()
  let child =
    channel(files, fn(token) {
      process.send(seen, token)
      Ok(#("ada", [], None))
    })
  let assert Ok(tree) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start
  let gateway = fn(name) {
    let assert Ok(channel) =
      ffi.open_grpc(
        name:,
        host: "localhost",
        port:,
        certificates: ffi.Certificates(
          authority: files <> "/ca.crt",
          certificate: files <> "/" <> name <> ".crt",
          key: files <> "/" <> name <> ".key",
        ),
      )
    ask(channel, 20)
  }
  let answer = test_(seen, gateway)
  let down = process.monitor(tree.pid)
  process.unlink(tree.pid)
  process.send_exit(tree.pid)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(down, fn(down) { down })
    |> process.selector_receive(5000)
  answer
}

/// A channel connects after it is opened, so a call without an answer is made
/// again for two seconds.
fn ask(channel: ffi.Channel, times: Int) -> Result(BitArray, ffi.Failure) {
  let answer =
    ffi.call_grpc(
      channel,
      path: check_request,
      message: question(),
      timeout_ms: 3000,
      from: <<>>,
      with: fn(_, message) { message },
    )
  case answer {
    Error(ffi.Unreachable(_)) if times > 1 -> {
      process.sleep(100)
      ask(channel, times - 1)
    }
    Ok(_)
    | Error(ffi.Refused(..))
    | Error(ffi.Timeout)
    | Error(ffi.Unreachable(_)) -> answer
  }
}

fn question() -> BitArray {
  let entry = fn(key, value) {
    let value = protobuf.bytes(2, protobuf.text(3, value))
    protobuf.bytes(1, protobuf.message([protobuf.text(1, key), value]))
  }
  protobuf.message([
    protobuf.text(1, "crm"),
    protobuf.text(2, "tools/call"),
    protobuf.bytes(3, <<entry("token", "tok"):bits, entry("routes", ""):bits>>),
    protobuf.text(4, "{\"name\":\"find\"}"),
  ])
}

pub fn only_our_gateway_gets_an_answer_test() -> Nil {
  use files <- certificates.with_certificates
  use seen, gateway <- started(files)
  let assert Ok(<<0x1a, _:bits>>) = gateway("gateway")
  assert process.receive(seen, 0) == Ok("tok")
  let assert Error(_) = gateway("gateway-stranger")
  assert string.contains(without_a_certificate(), "certificate required")
  // The hub was not even asked.
  assert process.receive(seen, 0) == Error(Nil)
}

/// What `openssl` prints about a connection that shows no certificate.
fn without_a_certificate() -> String {
  let address = "localhost:" <> int.to_string(port)
  let printed =
    shellout.command(
      run: "openssl",
      with: ["s_client", "-connect", address, "-alpn", "h2", "-ign_eof"],
      in: ".",
      opt: [],
    )
  case printed {
    Ok(text) | Error(#(_, text)) -> text
  }
}

pub fn without_its_files_the_channel_does_not_start_test() -> Nil {
  let child = channel("/nowhere", fn(_) { Ok(#("ada", [], None)) })
  process.trap_exits(True)
  let assert Error(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start
  process.trap_exits(False)
}
