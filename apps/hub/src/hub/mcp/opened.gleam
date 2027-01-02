//// A tool that opens an address opens one that a person wrote or that its server
//// showed. Any other one was made up by the model, and with it a page could make
//// the model carry what it knows to the owner of a host: where the person lets
//// the agent send by itself, it is opened and written down, otherwise the person
//// is asked, and where the installation or a team decides, it is refused.

import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/file_api
import hub/held_call.{type Call}
import hub/mcp/free_call
import hub/person_calls
import hub/previous_result
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
import mcp_hub
import person_autonomy
import sessions
import storage
import wisp.{type Response}

const unknown_text =
  "not opened: neither the person nor this server has shown this address in the conversation. Open one that you have read, letter by letter, search for the page, or ask the person for its address"

/// What becomes of an address that nobody has shown.
type Unshown {
  Opened
  Asked
  Refused
}

fn unshown(governed: person_calls.Governed) -> Unshown {
  case governed {
    person_calls.ByLevel -> Refused
    person_calls.ByPerson(resolved:, ..) -> {
      let locked =
        list.any(resolved.aspects, fn(setting) {
          setting.aspect == person_autonomy.Send && setting.locked
        })
      case locked, person_calls.leaves(governed, person_autonomy.Send) {
        True, _ -> Refused
        False, True -> Opened
        False, False -> Asked
      }
    }
  }
}

/// What the model reads about such a tool before it calls it.
pub fn rule(tool: mcp_hub.Tool, governed: person_calls.Governed) -> String {
  case tool.opens, mcp_hub.asks(tool.mode) {
    Some(argument), False -> {
      let shown =
        "\nTake `"
        <> argument
        <> "` as it is from the words of the person or from an answer of this server."
      let other = case unshown(governed) {
        Opened -> ""
        Asked -> shown <> " The person is asked about any other address."
        Refused -> shown <> " Any other address is refused."
      }
      other <> one_only(tool, argument)
    }
    Some(_), True | None, _ -> ""
  }
}

fn one_only(tool: mcp_hub.Tool, argument: String) -> String {
  let kind = decode.at(["properties", argument, "type"], decode.string)
  case json.parse(tool.input_schema, kind) {
    Ok("array") -> " Give one address in a call: a list of one."
    Ok(_) | Error(_) -> ""
  }
}

/// `next` gets the address that the call opens, if its tool opens one. `ask`
/// puts the call before the person instead.
pub fn checked(
  context: Context,
  call: Call,
  tool: mcp_hub.Tool,
  governed: person_calls.Governed,
  ask: fn() -> Response,
  next: fn(Option(String)) -> Response,
) -> Response {
  case tool.opens {
    None -> next(None)
    Some(argument) ->
      case address(call, tool) {
        None ->
          send_reply.done(
            "not opened: `" <> argument <> "` must be one address",
          )
        Some(address) -> {
          let proceed = fn() { next(Some(address)) }
          known(context, call, tool.server, address, proceed, fn() {
            case unshown(governed) {
              Opened -> written_down(context, call, proceed)
              Asked -> ask()
              Refused ->
                held_call.refuse(context, call, "unknown_address", unknown_text)
            }
          })
        }
      }
  }
}

/// Keeps what the server showed in its answer to a call that a person allowed.
pub fn shown(
  context: Context,
  call: Call,
  tool: mcp_hub.Tool,
  outcome: mcp_calls.Outcome,
) -> Nil {
  case outcome {
    mcp_calls.Answered(text: result) -> {
      let kept =
        mcp_calls.keep_answer(
          context.database,
          turn_id: call.grant.turn_id,
          call_id: call.id,
          tool: call.tool,
          arguments: call.arguments,
          session_id: call.grant.session_id,
          address: address(call, tool),
          result:,
        )
      case kept {
        Ok(Nil) -> Nil
        Error(refusal) ->
          wisp.log_error("mcp answer not kept: " <> string.inspect(refusal))
      }
    }
    mcp_calls.Refused(_)
    | mcp_calls.Failed
    | mcp_calls.NoAnswer
    | mcp_calls.Rejected(_) -> Nil
  }
}

/// The argument is the address, or a list with one. A longer list would give the
/// model that many more choices within the limit of calls of a turn.
fn address(call: Call, tool: mcp_hub.Tool) -> Option(String) {
  use argument <- option.then(tool.opens)
  let listed =
    decode.list(decode.string)
    |> decode.then(fn(addresses) {
      case addresses {
        [address] -> decode.success(address)
        [] | [_, _, ..] -> decode.failure("", "one address")
      }
    })
  let one = decode.one_of(decode.string, [listed])
  json.parse(call.arguments, decode.at([argument], one))
  |> option.from_result
}

fn known(
  context: Context,
  call: Call,
  server: String,
  address: String,
  next: fn() -> Response,
  otherwise: fn() -> Response,
) -> Response {
  let session_id = call.grant.session_id
  case sessions.read_session(context.turns, session_id:) {
    Error(refusal) -> reply.refuse(refusal)
    Ok(entries) -> {
      let written =
        list.filter_map(entries, fn(entry) {
          use <- bool.guard(
            entry.undone || entry.correction == Some(sessions.Cancelled),
            Error(Nil),
          )
          previous_result.by_people(entry.text) |> file_api.without_files |> Ok
        })
      case
        mcp_calls.may_open(
          context.database,
          session_id:,
          server:,
          address:,
          written:,
        )
      {
        Error(refusal) -> free_call.refused(refusal)
        Ok(True) -> next()
        Ok(False) -> otherwise()
      }
    }
  }
}

/// The log says which call opened an address of the model's own.
fn written_down(
  context: Context,
  call: Call,
  next: fn() -> Response,
) -> Response {
  let grant = call.grant
  let written = {
    use person <- result.try(
      access.owner(context, grant.session_id)
      |> result.replace_error(storage.Unavailable),
    )
    audit.record_action(
      context.database,
      audit.Action(
        actor: audit.Engine,
        on_behalf_of: Some(person),
        name: "mcp.new_address",
        target: send_record.request_id(grant.turn_id, call.id),
        outcome: audit.Allowed,
        facts: dict.from_list([
          #("turn_id", audit.Code(grant.turn_id)),
          #("tool", audit.Code(call.tool)),
        ]),
      ),
    )
  }
  case written {
    Ok(_) -> next()
    Error(_) -> reply.problem("try_again", 503)
  }
}
