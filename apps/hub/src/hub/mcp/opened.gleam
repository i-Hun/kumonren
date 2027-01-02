//// A tool that opens an address opens one that a person wrote or that its server
//// showed. Any other one was made up by the model, and with it a page could make
//// the model carry what it knows to the owner of a host. By default it is opened
//// and written down: a person who is asked about sends is asked, and where the
//// installation, the team or the card asks about them, it is refused. The
//// installation can refuse it everywhere instead.

import approval_rules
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
import hub/autonomy
import hub/ceiling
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

fn unshown(
  context: Context,
  session_id: String,
  governed: person_calls.Governed,
) -> Result(Unshown, ceiling.Unread) {
  // The limits of the installation, the team and the card together.
  use limited <- result.map(ceiling.of_session(
    context,
    context.database,
    session_id,
  ))
  let locked =
    person_autonomy.locked(
      autonomy.ceiling(limited.autonomy),
      person_autonomy.Send,
    )
  let refused = case context.mcp {
    Some(mcp) -> mcp.refuse_new_addresses
    None -> False
  }
  use <- bool.guard(refused || locked, Refused)
  case governed {
    // A team has no person's mode.
    person_calls.ByLevel(..) -> Opened
    // A conversation that a key pays for follows what its person asks about.
    person_calls.ByProgram(..) ->
      case person_calls.asks_about(governed, person_autonomy.Send) {
        True -> Asked
        False -> Opened
      }
    person_calls.ByPerson(..) ->
      case person_calls.leaves(governed, person_autonomy.Send) {
        True -> Opened
        False -> Asked
      }
  }
}

/// What the model reads about such a tool before it calls it.
pub fn rule(
  context: Context,
  session_id: String,
  governed: person_calls.Governed,
  tool: mcp_hub.Tool,
) -> String {
  case tool.opens, mcp_hub.asks(tool.mode) {
    Some(argument), False -> {
      let shown =
        "\nTake `"
        <> argument
        <> "` as it is from the words of the person or from an answer of this server."
      let other = case unshown(context, session_id, governed) {
        Ok(Opened) -> ""
        Ok(Asked) -> shown <> " The person is asked about any other address."
        Ok(Refused) | Error(ceiling.Unread) ->
          shown <> " Any other address is refused."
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
            case unshown(context, call.grant.session_id, governed) {
              Ok(Opened) -> written_down(context, call, proceed)
              Ok(Asked) -> ask()
              Ok(Refused) ->
                held_call.refuse(context, call, "unknown_address", unknown_text)
              Error(ceiling.Unread) -> reply.problem("try_again", 503)
            }
          })
        }
      }
  }
}

/// A yes of the automatic approver is no look at the address: nobody saw it, so
/// the same rule holds as for a call that went without a question.
pub fn unseen(
  context: Context,
  call: Call,
  tool: mcp_hub.Tool,
  governed: person_calls.Governed,
  request_id: String,
  next: fn() -> Response,
) -> Response {
  use <- bool.lazy_guard(tool.opens == None, next)
  case approval_rules.automatically_answered(context.database, request_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(False) -> next()
    Ok(True) -> {
      let ask = fn() { to_people(context, call, request_id) }
      use _ <- checked(context, call, tool, governed, ask)
      next()
    }
  }
}

/// Takes the automatic yes back and leaves the question to the people.
fn to_people(context: Context, call: Call, request_id: String) -> Response {
  let grant = call.grant
  let reopened = {
    use tx <- storage.transaction(context.database, fn(_) { Nil })
    use _ <- result.try(
      sessions.lock_claim(
        tx,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.replace_error(Nil),
    )
    approval_rules.require_human(tx, request_id) |> result.replace_error(Nil)
  }
  case reopened {
    Ok(True) -> send_reply.waiting()
    Ok(False) ->
      held_call.refuse(context, call, "unknown_address", unknown_text)
    Error(Nil) -> reply.problem("try_again", 503)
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
    mcp_calls.Answered(text: result)
    | mcp_calls.AnsweredWithDiagnostic(stored: result, ..) -> {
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
    | mcp_calls.Rejected(_)
    | mcp_calls.ServerUnauthorized -> Nil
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
