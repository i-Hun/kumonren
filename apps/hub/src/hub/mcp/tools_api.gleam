//// The tools of the model for MCP servers: find, describe and call, one call or
//// a list of them. The model never gets a list of everything behind the gateway.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/approval_target as target
import hub/context.{type Context, type McpTools, McpTools}
import hub/held_call.{type Call, Call}
import hub/mcp/bindings
import hub/mcp/call_list
import hub/mcp/caller.{type Caller}
import hub/mcp/free_call
import hub/mcp/opened
import hub/mcp/person_key
import hub/mcp/plan_step
import hub/mcp/settlement
import hub/person_calls
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
import mcp_hub
import sessions
import wisp.{type Response}

const find_tool = "find_tools"

const describe_tool = "describe_tool"

const no_such_tool = "there is no such tool. Find one with find_tools"

const call_shape =
  "{\"tool\": string, \"arguments\": object}, with numbers of up to 15 digits and no large exponent"

/// The tools of a grant: these only when there is a gateway.
pub fn granted(context: Context, tools: List(String)) -> List(String) {
  case context.mcp {
    Some(_) -> list.append(tools, ours())
    None -> tools
  }
}

/// Who asks, and what they may use now.
type Asker {
  Asker(
    context: Context,
    mcp: McpTools,
    token: String,
    caller: Caller,
    reader: mcp_calls.Reader,
    governed: person_calls.Governed,
  )
}

fn ours() -> List(String) {
  [find_tool, describe_tool, caller.call_tool, caller.call_tools]
}

/// Whether `run` serves the tool of this name.
pub fn is_ours(tool: String) -> Bool {
  list.contains(ours(), tool)
}

/// Written agents can use only named tools. A list takes its arguments from a file.
pub fn run(
  context: Context,
  mcp: McpTools,
  token: String,
  call: Call,
  reader reader: mcp_calls.Reader,
) -> Response {
  case caller.of_grant(context, call.grant) {
    Error(refusal) -> refused(refusal)
    Ok(who) -> {
      use governed <- governed(context, call)
      let store = caller.catalog(who, mcp.catalog)
      let catalog = person_calls.catalog(context, governed, store)
      let mcp = McpTools(..mcp, catalog:)
      let asker = Asker(context:, mcp:, token:, caller: who, reader:, governed:)
      let checked = fn(call, missing, refs, next) {
        use tools, plan, recheck <- bindings.checked(
          context,
          mcp,
          who,
          call,
          refs,
          missing,
        )
        let response = next(tools, plan, recheck)
        case caller.recheck(context, token, who) {
          Error(why) -> refused(why)
          Ok(Nil) -> response
        }
      }
      use <- bool.lazy_guard(call.tool == caller.call_tools, fn() {
        let missing = fn(tool) { "not done: " <> tool <> ": " <> no_such_tool }
        let check = fn(refs, next) {
          use tools, _, _ <- checked(call, missing, refs)
          next(tools)
        }
        use tools, next <- call_list.run(context, call, check)
        use <- person_key.all(mcp.keys, who.person, tools)
        case caller.recheck(context, token, who) {
          Error(why) -> refused(why)
          Ok(Nil) -> next()
        }
      })
      let text = fn(name) {
        json.parse(call.arguments, decode.at([name], decode.string))
      }
      case call.tool == find_tool, call.tool == describe_tool {
        True, _ -> with(text("text"), "{\"text\": string}", find(asker, _))
        _, True ->
          with(text("tool"), "{\"tool\": string}", describe(
            asker,
            call.grant.session_id,
            _,
          ))
        _, _ -> {
          use #(tool, arguments) <- with(
            mcp_calls.read_call(call.arguments),
            call_shape,
          )
          let direct = Call(..call, tool:, arguments:)
          let missing = fn(_) { "not sent: " <> no_such_tool }
          use tools, binding, recheck <- checked(direct, missing, [tool])
          case tools {
            [#(_, about)] -> {
              let once = fn(step, plan, asked) {
                call_once(asker, about, step, Some(plan), asked)
              }
              let row = Call(..call, tool:)
              use <- plan_step.run(context, row, binding, recheck, once)
              use asked <- held_call.asked(context, direct)
              let route = target.fingerprint(about.place)
              let action =
                Call(..direct, arguments: target.bind(arguments, route))
              use <- held_call.recorded(context, action)
              use <- free_call.recorded(context, direct, route)
              call_once(asker, about, direct, None, asked)
            }
            _ -> reply.defect("a call without its tool")
          }
        }
      }
    }
  }
}

fn governed(
  context: Context,
  call: Call,
  next: fn(person_calls.Governed) -> Response,
) -> Response {
  case person_calls.of(context, call.grant.session_id) {
    Ok(governed) -> next(governed)
    Error(person_calls.Unread) -> reply.problem("try_again", 503)
  }
}

/// The model hears what a call has to look like.
fn with(
  value: Result(a, error),
  shape: String,
  next: fn(a) -> Response,
) -> Response {
  case value {
    Ok(value) -> next(value)
    Error(_) -> send_reply.done("not done: the arguments must be " <> shape)
  }
}

pub fn refused(refusal: mcp_hub.CallerRefusal) -> Response {
  case refusal {
    mcp_hub.NotSignedIn -> reply.problem("unauthorized", 401)
    mcp_hub.TurnOver -> reply.refuse(sessions.ClaimLost)
    mcp_hub.Undecided -> reply.problem("try_again", 503)
    mcp_hub.Broken(detail:) -> reply.defect("mcp caller: " <> detail)
  }
}

/// The best few tools for some words, without their arguments.
fn find(asker: Asker, text: String) -> Response {
  let report = fn(problem) { wisp.log_error("mcp catalog: " <> problem) }
  let caller.Caller(person:, scopes:, ..) = asker.caller
  case
    mcp_hub.find_tools(
      asker.mcp.catalog,
      asker.mcp.keys,
      scopes:,
      person:,
      text:,
      report:,
    )
  {
    Error(refusal) -> unavailable(refusal)
    Ok(None) ->
      send_reply.done(
        "no MCP tools are available to you. An administrator can connect a server on the Tool servers page.",
      )
    Ok(Some([])) ->
      send_reply.done("no tool fits. Try other words, in English too")
    Ok(Some(tools)) ->
      list.map(tools, fn(tool) {
        tool.reference
        <> about(tool.mode)
        <> person_key.hint(tool.not_connected)
        <> ": "
        <> tool.description
      })
      |> string.join("\n")
      |> send_reply.done
  }
}

fn about(mode: mcp_hub.Mode) -> String {
  case mcp_hub.asks(mode) {
    True -> " (a person has to allow each call)"
    False -> ""
  }
}

fn alone(mode: mcp_hub.Mode) -> String {
  case mode == mcp_hub.ask_alone {
    True -> " (in call_tools, a file with it may hold no other tool)"
    False -> ""
  }
}

/// One tool with the schema of its arguments.
fn describe(asker: Asker, session_id: String, reference: String) -> Response {
  use tool <- known(asker, reference, no_such_tool)
  send_reply.done(
    reference
    <> about(tool.mode)
    <> alone(tool.mode)
    <> ": "
    <> tool.description
    <> opened.rule(asker.context, session_id, asker.governed, tool)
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
  let scopes = asker.caller.scopes
  case mcp_hub.describe_tool(asker.mcp.catalog, scopes:, reference:) {
    Ok(tool) ->
      case caller.recheck(asker.context, asker.token, asker.caller) {
        Error(why) -> refused(why)
        Ok(Nil) -> next(tool)
      }
    Error(refusal) if refusal == mcp_hub.NoSuchTool -> send_reply.done(missing)
    Error(refusal) -> unavailable(refusal)
  }
}

pub fn unavailable(refusal: mcp_hub.CatalogRefusal) -> Response {
  case refusal == mcp_hub.CatalogUnavailable {
    True -> reply.problem("try_again", 503)
    False -> reply.defect("mcp catalog: " <> string.inspect(refusal))
  }
}

/// A question already asked counts even when the tool asks no more.
fn call_once(
  asker: Asker,
  about: mcp_hub.Tool,
  call: Call,
  plan: Option(bindings.Plan),
  asked: Option(String),
) -> Response {
  let context = asker.context
  let owner = option.map(plan, fn(plan) { plan.id })
  use previous <- plan_step.allowed(context, call, plan, about, asked)
  let arguments =
    target.action(call.arguments, target.fingerprint(about.place), owner)
  use <- bool.lazy_guard(previous != None && previous != Some(arguments), fn() {
    bindings.refusal(
      context,
      asker.caller,
      call,
      person_key.no_key_to_string(person_key.Unusable),
    )
  })
  use key <- person_key.with(asker.mcp.keys, about, asker.caller.person)
  let needs_yes = previous != None || mcp_hub.asks(about.mode)
  case key, previous {
    Ok(key), _ if needs_yes -> held(asker, about, key, call, arguments, owner)
    Ok(key), _ -> {
      let ask = fn() { held(asker, about, key, call, arguments, owner) }
      use address <- opened.checked(context, call, about, asker.governed, ask)
      use decided <- person_calls.noting(
        context,
        asker.governed,
        asker.caller.scopes,
        call.tool,
        unavailable,
      )
      use <- free_call.run(
        context,
        call,
        place: about.place,
        plan: owner,
        address:,
        limit: about.turn_limit,
        timeout_ms: asker.mcp.timeout_ms,
        decided:,
      )
      send(asker, about, key, call, owner)
    }
    Error(why), _ ->
      bindings.refusal(
        context,
        asker.caller,
        call,
        person_key.no_key_to_string(why),
      )
  }
}

/// The call that a person is asked about, and sends once they allowed it.
fn held(
  asker: Asker,
  about: mcp_hub.Tool,
  key: Option(#(String, String)),
  call: Call,
  arguments: String,
  owner: Option(String),
) -> Response {
  let context = asker.context
  let action = Call(..call, arguments:)
  let view = held_call.view(call.arguments)
  use allowed <- held_call.run(context, action, view:)
  use <- opened.unseen(context, call, about, asker.governed, allowed.request_id)
  use <- send_record.approved_mcp(
    context.database,
    call.grant,
    call.id,
    asker.mcp.timeout_ms,
  )
  let outcome = send(asker, about, key, call, owner)
  opened.shown(context, call, about, outcome)
  settlement.settle(context, action, allowed, outcome)
}

fn send(
  asker: Asker,
  tool: mcp_hub.Tool,
  key: mcp_hub.CallKey,
  call: Call,
  owner: Option(String),
) -> mcp_calls.Outcome {
  let Asker(context:, token:, caller: who, mcp:, ..) = asker
  use <- bool.guard(
    caller.recheck(context, token, who) != Ok(Nil),
    mcp_calls.Refused("turn_over"),
  )
  use <- bool.guard(
    bindings.permitted(
      context,
      call,
      who,
      mcp.catalog,
      mcp.keys,
      tool.mode,
      tool.place,
    )
      != Ok(bindings.Permitted(owner)),
    mcp_calls.Refused("unknown_tool"),
  )
  let outcome =
    mcp_calls.call_tool(
      mcp.gateway,
      token:,
      call_id: call.id,
      server: tool.server,
      tool: tool.name,
      protocol: tool.protocol,
      key: key.header,
      arguments: call.arguments,
      output: tool.output,
      reader: asker.reader,
      show_error_text: tool.show_error_text,
      meta: key.meta,
    )
  // A key that can be renewed is, so that the next call has a new one.
  use <- bool.guard(outcome != mcp_calls.ServerUnauthorized, outcome)
  case key.refused() {
    Ok(Nil) -> Nil
    Error(_) -> wisp.log_error("mcp key: a refused key was not marked old")
  }
  outcome
}
