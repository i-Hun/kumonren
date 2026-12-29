//// Bind a receiver to the existing approval action, not to its request id.
//// A retry still finds the same question and send record. Neither credentials
//// nor the receiver's URL belong in the card or in the downstream arguments.

import approvals
import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub

pub fn fingerprint(place: String) -> String {
  crypto.hash(crypto.Sha256, <<place:utf8>>) |> bit_array.base16_encode
}

/// The hub builds the first line. Neither a JSON object nor the hub's list
/// heading can start with it. The rest is the exact text shown to the person.
pub fn bind(arguments: String, target: String) -> String {
  "@route:" <> target <> "\n" <> arguments
}

/// Only the hub assigns a plan to an action. The gateway supplies the actual
/// destination and arguments again, not the plan id.
pub fn action(
  arguments: String,
  route: String,
  plan: Option(String),
) -> String {
  case plan {
    None -> bind(arguments, route)
    Some(id) -> bind(arguments, route <> "#" <> id)
  }
}

pub fn plan(arguments: String) -> Option(String) {
  case string.split_once(arguments, "\n") {
    Ok(#("@route:" <> header, _)) ->
      string.split_once(header, "#")
      |> result.map(fn(pair) { pair.1 })
      |> option.from_result
    _ -> None
  }
}

pub fn shown(arguments: String) -> String {
  case arguments {
    "@route:" <> rest ->
      case string.split_once(rest, "\n") {
        Ok(#(_, text)) -> text
        Error(Nil) -> arguments
      }
    _ -> arguments
  }
}

/// One entry per distinct tool at the time the file was checked. References
/// are server/tool names: neither comma nor equals is a name character.
pub fn routes(tools: List(#(String, mcp_hub.Tool))) -> String {
  list.map(tools, fn(pair) { pair.0 <> "=" <> fingerprint({ pair.1 }.place) })
  |> string.join(",")
}

/// Old questions without a binding authorize no destination.
pub fn read(
  arguments: String,
) -> Result(Dict(String, String), approvals.Refusal) {
  case string.split_once(arguments, "\n") {
    Ok(#("@route:" <> routes, _)) -> read_routes(routes)
    _ -> Error(approvals.ApprovalStale)
  }
}

pub fn read_routes(
  routes: String,
) -> Result(Dict(String, String), approvals.Refusal) {
  string.split(routes, ",")
  |> list.try_map(string.split_once(_, "="))
  |> result.map(dict.from_list)
  |> result.replace_error(approvals.ApprovalStale)
}

pub fn lookup(
  routes: Dict(String, String),
  tool: String,
) -> Result(String, approvals.Refusal) {
  dict.get(routes, tool) |> result.replace_error(approvals.ApprovalStale)
}
