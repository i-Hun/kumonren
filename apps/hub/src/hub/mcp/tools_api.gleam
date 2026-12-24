//// The tools of the model for MCP servers: find, describe and call, one call or
//// a list of them. The model never gets a list of everything behind the gateway.

import approvals
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type McpTools, McpTools}
import hub/gateway
import hub/held_call.{type Allowed, type Call, Call}
import hub/mcp/call_list
import hub/mcp/caller.{type Caller}
import hub/mcp/free_call
import hub/reply
import hub/send_reply
import hub/written_agent
import identity
import mcp_calls
import mcp_hub
import sessions
import wisp.{type Response}

const find_tool = "find_tools"

const describe_tool = "describe_tool"

const no_such_tool = "there is no such tool. Find one with find_tools"

const call_shape =
  "{\"tool\": string, \"arguments\": object}, with numbers of up to 15 digits and no large exponent"

/// A person can look through so many calls at the most.
const list_limit = 1000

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
    grant: identity.Grant,
    token: String,
    caller: Caller,
    /// The answer goes to a file and not to the model.
    whole: Bool,
  )
}

fn ours() -> List(String) {
  [find_tool, describe_tool, caller.call_tool, caller.call_tools]
}

pub fn is_ours(tool: String) -> Bool {
  list.contains(ours(), tool)
}

/// Runs a call of one of our tools. For an agent that people wrote there are only
/// the tools that it names. `arguments` are the text of the model, or the text of
/// its file for a list of calls.
pub fn run(
  context: Context,
  mcp: McpTools,
  token: String,
  call: Call,
  whole whole: Bool,
) -> Response {
  let grant = call.grant
  let agent =
    written_agent.of(context, grant) |> result.replace_error(mcp_hub.Undecided)
  case agent, caller.of_grant(context, grant) {
    Error(refusal), _ | _, Error(refusal) -> refused(refusal)
    Ok(agent), Ok(who) -> {
      let mcp = case agent {
        None -> mcp
        Some(agent) ->
          McpTools(..mcp, catalog: mcp_hub.only(mcp.catalog, agent.tools))
      }
      let asker = Asker(context:, mcp:, grant:, token:, caller: who, whole:)
      use <- bool.lazy_guard(call.tool == caller.call_tools, fn() {
        allow_list(asker, call)
      })
      let text = fn(name) {
        json.parse(call.arguments, decode.at([name], decode.string))
      }
      case call.tool == find_tool, call.tool == describe_tool {
        True, _ -> with(text("text"), "{\"text\": string}", find(asker, _))
        _, True -> with(text("tool"), "{\"tool\": string}", describe(asker, _))
        _, _ -> {
          use #(tool, arguments) <- with(
            mcp_calls.read_call(call.arguments),
            call_shape,
          )
          call_once(asker, Call(..call, tool:, arguments:))
        }
      }
    }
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

fn refused(refusal: mcp_hub.CallerRefusal) -> Response {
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
  let caller.Caller(person:, scopes:) = asker.caller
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
    Ok([]) -> send_reply.done("no tool fits. Try other words, in English too")
    Ok(tools) ->
      list.map(tools, fn(tool) {
        tool.reference
        <> about(tool.asks)
        <> connection(tool.not_connected)
        <> ": "
        <> tool.description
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

fn connection(not_connected: Option(String)) -> String {
  case not_connected {
    None -> ""
    Some(server) -> " (works after " <> connect(server) <> ")"
  }
}

/// Only the person can do it, so the model has to pass it on.
fn connect(server: String) -> String {
  "the person who asks connects their own account of "
  <> server
  <> " in Kumoren"
}

/// One tool with the schema of its arguments.
fn describe(asker: Asker, reference: String) -> Response {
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
  let scopes = asker.caller.scopes
  case mcp_hub.describe_tool(asker.mcp.catalog, scopes:, reference:) {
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

/// Asks the person once about all calls of a list that need a yes. The number of
/// a call counts the lines that are not blank.
fn allow_list(asker: Asker, call: Call) -> Response {
  let no = fn(why) { send_reply.done("not done: " <> why) }
  case mcp_calls.read_calls(call.arguments) {
    Error(line) ->
      no("line " <> int.to_string(line) <> " must be " <> call_shape)
    Ok([]) -> no("the file has no calls")
    Ok(calls) -> {
      use <- bool.lazy_guard(list.length(calls) > list_limit, fn() {
        no("a file may have up to 1000 calls")
      })
      let last_id = call_list.row_id(call, list_limit)
      use <- bool.lazy_guard(!held_call.valid_id(last_id), fn() {
        reply.problem("invalid_body", 422)
      })
      let rows =
        list.index_map(calls, fn(call, index) {
          call_list.Row(number: index + 1, tool: call.0, arguments: call.1)
        })
      // What a list asks for is settled once: the catalog may change while the
      // person decides, or after some of the calls were made.
      use <- call_list.settled(asker.context, call, rows)
      let tools = list.map(calls, fn(call) { call.0 }) |> list.unique
      use asking <- those_that_ask(asker, tools, [])
      list.filter(rows, fn(row) { list.contains(asking, row.tool) })
      |> call_list.settle(asker.context, call, rows, _)
    }
  }
}

/// Those of the tools that ask a person. All of them have to exist.
fn those_that_ask(
  asker: Asker,
  tools: List(String),
  found: List(String),
  next: fn(List(String)) -> Response,
) -> Response {
  case tools {
    [] -> next(found)
    [reference, ..rest] -> {
      let missing = "not done: " <> reference <> ": " <> no_such_tool
      use tool <- known(asker, reference, missing)
      let found = case tool.asks {
        True -> [reference, ..found]
        False -> found
      }
      those_that_ask(asker, rest, found, next)
    }
  }
}

/// Sends a call through the gateway, at most once. The same `call_id` again
/// gives what became of the first one.
fn call_once(asker: Asker, call: Call) -> Response {
  let context = asker.context
  // What became of the call counts also when the tool is gone, and a person who
  // was asked decides also when the tool asks no more.
  use asked <- held_call.asked(context, call)
  use <- held_call.recorded(context, call)
  use <- free_call.recorded(context, call)
  use about <- known(asker, call.tool, "not sent: " <> no_such_tool)
  use key <- keyed(asker, about)
  let hides = gateway.hides(call.arguments)
  case key {
    Ok(key) if asked || about.asks -> {
      use allowed <- held_call.run(context, call, hides:)
      send(asker, about, key, call) |> settle(context, call, allowed, _)
    }
    Ok(key) -> {
      use <- free_call.run(context, call)
      send(asker, about, key, call)
    }
    // A yes may be there already, and no later call may use it.
    Error(text) if asked -> {
      use allowed <- held_call.run(context, call, hides:)
      use <- unsent(context, call, allowed, text)
      held_call.recorded(context, call, used_without_record)
    }
    // Nobody is asked about a call that cannot go out.
    Error(text) -> send_reply.done(text)
  }
}

/// The key that the gateway needs before it asks the hub, or what the model hears
/// without it. It is read for each try, so a key that was taken away while a
/// person decided is not sent. Every call of a server with personal keys stops here
/// when the person has none.
fn keyed(
  asker: Asker,
  tool: mcp_hub.Tool,
  next: fn(Result(Option(#(String, String)), String)) -> Response,
) -> Response {
  let person = asker.caller.person
  let not_connected = mcp_hub.NotConnected(tool.server)
  case mcp_hub.key_for_gateway(asker.mcp.keys, tool, person:) {
    Ok(key) -> next(Ok(key))
    Error(refusal) if refusal == not_connected ->
      next(Error("not sent: it works after " <> connect(tool.server)))
    Error(refusal) if refusal == mcp_hub.CatalogUnavailable ->
      reply.problem("try_again", 503)
    Error(refusal) -> {
      wisp.log_error("mcp key: " <> string.inspect(refusal))
      next(Error(
        "not sent: the key of this server cannot be used, and only who runs Kumoren can change that",
      ))
    }
  }
}

fn send(
  asker: Asker,
  tool: mcp_hub.Tool,
  key: Option(#(String, String)),
  call: Call,
) -> mcp_calls.Outcome {
  mcp_calls.call_tool(
    asker.mcp.gateway,
    token: asker.token,
    call_id: call.id,
    server: tool.server,
    tool: tool.name,
    protocol: tool.protocol,
    key:,
    arguments: call.arguments,
    output: tool.output,
    whole: asker.whole,
  )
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
  let finish = held_call.finish(context, call, allowed, _)
  let unsent = fn(text, otherwise) {
    unsent(context, call, allowed, text, otherwise)
  }
  case outcome {
    mcp_calls.Answered(text:) -> finish(Ok(text))
    mcp_calls.Failed -> {
      use <- unsent("not sent: the gateway failed")
      finish(Error(Nil))
    }
    mcp_calls.NoAnswer -> {
      use <- unsent("not sent: the gateway gave no clear answer")
      finish(Error(Nil))
    }
    // The same call was sent twice to us, and the other one got the yes.
    mcp_calls.Refused(code:) -> {
      use <- unsent("not sent: the hub refused it: " <> code)
      held_call.recorded(context, call, used_without_record)
    }
  }
}

/// Uses up the yes of a call that was not sent. `otherwise` answers when it is
/// used already.
fn unsent(
  context: Context,
  call: Call,
  allowed: Allowed,
  text: String,
  otherwise: fn() -> Response,
) -> Response {
  case held_call.close(context, call, allowed, text) {
    Ok(Nil) -> send_reply.done(text)
    Error(refusal) if refusal == approvals.AlreadyUsed -> otherwise()
    Error(refusal) ->
      held_call.not_begun(context, call, held_call.Stored(refusal))
  }
}

fn used_without_record() -> Response {
  reply.defect("a used yes without a send record")
}
