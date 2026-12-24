//// `ExtMcp`, the gRPC service through which agentgateway asks about every MCP
//// request and result (ADR-0006). The message numbers are those of
//// `ext_mcp.proto` of agentgateway 1.8.1.

import ffi
import gleam/bit_array
import gleam/erlang/process.{type Pid}
import gleam/list
import gleam/result
import mcp_hub/decide_call/handler
import mcp_hub/ports
import protobuf

const service = "/agentgateway.dev.ext_mcp.ExtMcp/"

/// Statuses of gRPC. To the gateway each of them is a no.
const invalid_argument = 3

const unimplemented = 12

/// Where the hub listens for the gateway, and the PEM files of both sides:
/// the authority that signs certificates of gateways, and our own pair.
pub type Channel {
  Channel(
    bind: String,
    port: Int,
    authority: String,
    certificate: String,
    key: String,
  )
}

pub fn start(
  channel: Channel,
  calls: ports.Calls(caller),
  report: fn(String) -> Nil,
) -> Result(Pid, String) {
  let Channel(bind:, port:, authority:, certificate:, key:) = channel
  use path, message <- ffi.serve_grpc(
    "mcp_decisions",
    bind,
    port,
    authority,
    certificate,
    key,
  )
  answer(calls, report, path, message)
}

/// The answer to one question, or a status that is not OK.
pub fn answer(
  calls: ports.Calls(caller),
  report: fn(String) -> Nil,
  path: String,
  message: BitArray,
) -> Result(BitArray, Int) {
  case path {
    _ if path == service <> "CheckRequest" -> {
      use command <- result.map(
        question(message) |> result.replace_error(invalid_argument),
      )
      case handler.handle(calls, command) {
        Ok(Nil) -> pass()
        Error(refusal) -> refuse(refusal, report)
      }
    }
    // The gateway asks about a result only after a yes to its call.
    _ if path == service <> "CheckResponse" -> Ok(pass())
    _ -> Error(unimplemented)
  }
}

fn question(message: BitArray) -> Result(handler.Command, Nil) {
  use fields <- result.try(protobuf.read(message))
  let text = fn(bytes) { bit_array.to_string(bytes) }
  use servers <- result.try(list.try_map(protobuf.get_all(fields, 1), text))
  use method <- result.try(text(protobuf.get_bytes(fields, 2)))
  use token <- result.try(metadata(protobuf.get_bytes(fields, 3), "token"))
  use params <- result.map(text(protobuf.get_bytes(fields, 4)))
  handler.Command(servers:, method:, params:, token:)
}

/// A text in a `google.protobuf.Struct`.
fn metadata(message: BitArray, key: String) -> Result(String, Nil) {
  use fields <- result.try(protobuf.read(message))
  list.find_map(protobuf.get_all(fields, 1), fn(entry) {
    use entry <- result.try(protobuf.read(entry))
    case protobuf.get_bytes(entry, 1) == bit_array.from_string(key) {
      False -> Error(Nil)
      True -> {
        use value <- result.try(protobuf.read(protobuf.get_bytes(entry, 2)))
        bit_array.to_string(protobuf.get_bytes(value, 3))
      }
    }
  })
}

fn pass() -> BitArray {
  protobuf.bytes(1, <<>>)
}

/// The client reads the code: it is all that it learns.
fn refuse(refusal: handler.Refusal, report: fn(String) -> Nil) -> BitArray {
  let code = case refusal {
    handler.OtherMethod -> "method_not_allowed"
    handler.NotOneTool -> "invalid_call"
    handler.Refused(ports.NotSignedIn) -> "unauthorized"
    handler.Refused(ports.TurnOver) -> "turn_over"
    handler.Refused(ports.UnknownTool) -> "unknown_tool"
    handler.Refused(ports.CallUndecided) -> "try_again"
    handler.Refused(ports.CallDefect(detail:)) -> {
      report(detail)
      "internal"
    }
  }
  let permission_denied = protobuf.number(1, 1)
  protobuf.bytes(
    3,
    protobuf.message([permission_denied, protobuf.text(2, code)]),
  )
}
