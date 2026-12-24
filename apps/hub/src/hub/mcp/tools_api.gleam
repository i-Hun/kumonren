//// The engine routes of the tools behind the gateway to MCP servers: find,
//// describe and call. The model never gets a list of all of them.

import approvals
import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context, type McpTools}
import hub/gateway
import hub/held_call.{type Allowed, type Call, Call}
import hub/mcp/caller
import hub/record
import hub/reply
import hub/send_record
import hub/send_reply
import hub/turn_access
import identity
import mcp_calls
import mcp_hub
import pog
import sessions
import wisp.{type Request, type Response}

const find_tool = "find_tools"

const describe_tool = "describe_tool"

const call_tool = "call_tool"

const no_such_tool = "there is no such tool. Find one with find_tools"

const arguments_text = "not sent: the arguments must be a JSON object"

/// The tools of a grant: these only when there is a gateway.
pub fn granted(context: Context, tools: List(String)) -> List(String) {
  case context.mcp {
    Some(_) -> list.append(tools, [find_tool, describe_tool, call_tool])
    None -> tools
  }
}

/// Who asks, and what they may use now.
type Asker {
  Asker(
    context: Context,
    mcp: McpTools,
    grant: identity.Grant,
    token: String,
    scopes: List(String),
  )
}

fn asked(
  request: Request,
  context: Context,
  turn_id: String,
  tool: String,
  decoder: Decoder(a),
  next: fn(Asker, a) -> Response,
) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running(request, context, turn_id)
  case context.mcp, list.contains(grant.tools, tool) {
    Some(mcp), True ->
      case decode.run(body, decoder) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(value) ->
          case caller.scopes_of(context, grant) {
            Error(refusal) -> refused(refusal)
            Ok(scopes) -> {
              let token = reply.bearer(request) |> result.unwrap("")
              next(Asker(context:, mcp:, grant:, token:, scopes:), value)
            }
          }
      }
    _, _ -> {
      turn_access.tool_refused(context, grant)
      reply.problem("tool_denied", 403)
    }
  }
}

fn refused(refusal: mcp_hub.CallerRefusal) -> Response {
  case refusal {
    mcp_hub.NotSignedIn -> reply.problem("unauthorized", 401)
    mcp_hub.TurnOver -> reply.refuse(sessions.ClaimLost)
    mcp_hub.Undecided -> reply.problem("try_again", 503)
    mcp_hub.Broken(detail:) -> reply.defect("mcp caller: " <> detail)
  }
}

/// The best few tools for some words, without their arguments.
pub fn find(request: Request, context: Context, turn_id: String) -> Response {
  let decoder = decode.at(["text"], decode.string)
  use asker, text <- asked(request, context, turn_id, find_tool, decoder)
  let report = fn(problem) { wisp.log_error("mcp catalog: " <> problem) }
  case
    mcp_hub.find_tools(asker.mcp.catalog, scopes: asker.scopes, text:, report:)
  {
    Error(refusal) -> unavailable(refusal)
    Ok([]) -> send_reply.done("no tool fits. Try other words, in English too")
    Ok(tools) ->
      list.map(tools, fn(tool) {
        tool.reference <> about(tool.asks) <> ": " <> tool.description
      })
      |> string.join("\n")
      |> send_reply.done
  }
}

fn about(asks: Bool) -> String {
  case asks {
    True -> " (a person has to allow each call)"
    False -> ""
  }
}

/// One tool with the schema of its arguments.
pub fn describe(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  let decoder = decode.at(["tool"], decode.string)
  use asker, reference <- asked(
    request,
    context,
    turn_id,
    describe_tool,
    decoder,
  )
  use tool <- known(asker, reference, no_such_tool)
  send_reply.done(
    reference
    <> about(tool.asks)
    <> ": "
    <> tool.description
    <> "\nJSON schema of the arguments: "
    <> tool.input_schema,
  )
}

fn known(
  asker: Asker,
  reference: String,
  missing: String,
  next: fn(mcp_hub.Tool) -> Response,
) -> Response {
  case
    mcp_hub.describe_tool(asker.mcp.catalog, scopes: asker.scopes, reference:)
  {
    Ok(tool) -> next(tool)
    Error(refusal) if refusal == mcp_hub.NoSuchTool -> send_reply.done(missing)
    Error(refusal) -> unavailable(refusal)
  }
}

fn unavailable(refusal: mcp_hub.CatalogRefusal) -> Response {
  case refusal == mcp_hub.CatalogUnavailable {
    True -> reply.problem("try_again", 503)
    False -> reply.defect("mcp catalog: " <> string.inspect(refusal))
  }
}

/// Sends a call through the gateway, at most once. The same `call_id` again
/// gives what became of the first one.
pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  let decoder = {
    use id <- decode.field("call_id", decode.string)
    use tool <- decode.field("tool", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(#(id, tool, arguments))
  }
  use asker, #(id, tool, arguments) <- asked(
    request,
    context,
    turn_id,
    call_tool,
    decoder,
  )
  use <- bool.guard(!held_call.valid_id(id), reply.problem("invalid_body", 422))
  case mcp_calls.arguments(arguments) {
    Error(Nil) -> send_reply.done(arguments_text)
    Ok(arguments) -> {
      let call = Call(grant: asker.grant, id:, tool:, arguments:)
      // The tool may be gone since the first time.
      use <- held_call.recorded(context, call)
      use <- new(context, call, mcp_calls.find_call)
      use about <- known(asker, tool, "not sent: " <> no_such_tool)
      case about.asks {
        True -> {
          let hides = gateway.hides(arguments)
          use allowed <- held_call.run(context, call, hides:)
          send(asker, about, call) |> settle(context, call, allowed, _)
        }
        False -> {
          use <- held_call.within_budget(context, call)
          use <- new(context, call, mcp_calls.start_call)
          send(asker, about, call) |> keep(context, call, _)
        }
      }
    }
  }
}

fn send(asker: Asker, tool: mcp_hub.Tool, call: Call) -> mcp_calls.Outcome {
  mcp_calls.call_tool(
    asker.mcp.gateway,
    token: asker.token,
    call_id: call.id,
    server: tool.server,
    tool: tool.name,
    protocol: tool.protocol,
    arguments: call.arguments,
  )
}

/// Goes on when the record has nothing about this call.
fn new(
  context: Context,
  call: Call,
  look: fn(pog.Connection, String, String, String, String) ->
    Result(mcp_calls.Earlier, mcp_calls.Refusal),
  next: fn() -> Response,
) -> Response {
  let turn_id = call.grant.turn_id
  case look(context.db, turn_id, call.id, call.tool, call.arguments) {
    Ok(mcp_calls.New) -> next()
    Ok(mcp_calls.Finished(result:)) -> send_reply.done(result)
    Ok(mcp_calls.Unfinished) -> send_reply.unknown()
    Ok(mcp_calls.Reused) ->
      held_call.refuse(context, call, "reused_call_id", held_call.reused_text)
    Error(mcp_calls.TryAgain) -> reply.problem("try_again", 503)
    Error(mcp_calls.Broken(detail:)) -> reply.defect("mcp call: " <> detail)
  }
}

fn unsent(outcome: mcp_calls.Outcome) -> String {
  case outcome {
    mcp_calls.Answered(text:) -> text
    mcp_calls.Refused(code:) -> "not sent: the hub refused it: " <> code
    mcp_calls.Failed(message:) -> "not sent: the gateway failed: " <> message
    mcp_calls.NoAnswer -> "not sent: the gateway did not answer"
  }
}

/// The record says whether the call was sent: the hub writes it before its yes
/// to the gateway. When it does not, the yes is used up now, so a late question
/// of the gateway gets a no.
fn settle(
  context: Context,
  call: Call,
  allowed: Allowed,
  outcome: mcp_calls.Outcome,
) -> Response {
  let text = unsent(outcome)
  let sent = case outcome {
    // The tool stopped asking for a yes before the hub decided.
    mcp_calls.Answered(_) -> True
    mcp_calls.Refused(_) | mcp_calls.Failed(_) | mcp_calls.NoAnswer -> False
  }
  case held_call.close(context, call, allowed, text, sent:) {
    Ok(Nil) -> send_reply.done(text)
    Error(refusal) if refusal == approvals.AlreadyUsed ->
      case outcome {
        mcp_calls.Answered(text:) ->
          held_call.finish(context, call, allowed, Ok(text))
        mcp_calls.Failed(_) | mcp_calls.NoAnswer ->
          held_call.finish(context, call, allowed, Error(Nil))
        // The same call was sent twice to us, and the other one got the yes.
        mcp_calls.Refused(_) -> {
          use <- held_call.recorded(context, call)
          reply.defect("a used yes without a send record")
        }
      }
    Error(refusal) ->
      held_call.not_begun(context, call, held_call.Stored(refusal))
  }
}

/// A call without a question. Only an answer goes into its record.
fn keep(context: Context, call: Call, outcome: mcp_calls.Outcome) -> Response {
  let entry = fn(result) { record.keep(context, called(context, call, result)) }
  let stored = fn(text) {
    let turn_id = call.grant.turn_id
    case
      mcp_calls.finish_call(
        context.db,
        turn_id:,
        call_id: call.id,
        result: text,
      )
    {
      Ok(Nil) -> Nil
      Error(refusal) ->
        wisp.log_error("mcp result not saved: " <> string.inspect(refusal))
    }
    send_reply.done(text)
  }
  case outcome {
    mcp_calls.Answered(text:) -> {
      entry(audit.Done)
      stored(text)
    }
    mcp_calls.Refused(_) -> {
      entry(audit.Denied)
      stored(unsent(outcome))
    }
    mcp_calls.Failed(_) | mcp_calls.NoAnswer -> {
      entry(audit.Unconfirmed)
      send_reply.unknown()
    }
  }
}

fn called(
  context: Context,
  call: Call,
  outcome: audit.Outcome,
) -> audit.Action {
  let grant = call.grant
  audit.Action(
    actor: audit.Engine,
    on_behalf_of: option.from_result(access.owner(context, grant.session_id)),
    name: "mcp.called",
    target: send_record.request_id(grant.turn_id, call.id),
    outcome:,
    facts: dict.from_list([
      #("turn_id", audit.Code(grant.turn_id)),
      #("tool", audit.Code(call.tool)),
    ]),
  )
}
