//// A tool that opens an address opens only one that a person wrote or that its
//// server showed. A page that tells the model to put what it knows into an address
//// gets nothing, because nobody has shown that address before.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/mcp/free_call
import hub/reply
import hub/send_reply
import mcp_calls
import mcp_hub
import sessions
import wisp.{type Response}

const unknown_text =
  "not opened: neither the person nor this server has shown this address in the conversation. Open one that you have read, letter by letter, search for the page, or ask the person for its address"

/// What the model reads about such a tool before it calls it.
pub fn rule(tool: mcp_hub.Tool) -> String {
  case tool.opens {
    Some(argument) if !tool.asks ->
      "\nTake `"
      <> argument
      <> "` as it is from the words of the person or from an answer of this server. Any other address is refused."
    Some(_) | None -> ""
  }
}

/// `next` gets the address that the call opens, if its tool opens one.
pub fn checked(
  context: Context,
  call: Call,
  tool: mcp_hub.Tool,
  next: fn(Option(String)) -> Response,
) -> Response {
  case tool.opens {
    None -> next(None)
    Some(argument) ->
      case json.parse(call.arguments, decode.at([argument], decode.string)) {
        Error(_) ->
          send_reply.done("not opened: `" <> argument <> "` must be an address")
        Ok(address) -> {
          use <- known(context, call, tool.server, address)
          next(Some(address))
        }
      }
  }
}

fn known(
  context: Context,
  call: Call,
  server: String,
  address: String,
  next: fn() -> Response,
) -> Response {
  let session_id = call.grant.session_id
  case sessions.read_session(context.turns, session_id:) {
    Error(refusal) -> reply.refuse(refusal)
    Ok(entries) -> {
      let written = list.map(entries, fn(entry) { entry.text })
      case
        mcp_calls.may_open(context.db, session_id:, server:, address:, written:)
      {
        Error(refusal) -> free_call.refused(refusal)
        Ok(may) -> {
          use <- bool.lazy_guard(may, next)
          held_call.refuse(context, call, "unknown_address", unknown_text)
        }
      }
    }
  }
}
