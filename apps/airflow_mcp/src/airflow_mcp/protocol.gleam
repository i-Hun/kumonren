//// MCP of 2026-07-28: each request stands alone, with the key of its person.

import airflow_mcp/airflow.{type Failure, type Site}
import airflow_mcp/answer
import airflow_mcp/session.{type Cookies}
import airflow_mcp/tools.{type Tool}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

const revision = "2026-07-28"

pub type Request {
  Request(
    /// A number or a text, and it goes back as it came.
    id: Json,
    method: String,
    tool: String,
    arguments: Dynamic,
  )
}

pub type Reply {
  Reply(Json)
  /// There is no key, or one that is over.
  NoKey
}

pub fn decoder() -> Decoder(Request) {
  let id =
    decode.one_of(decode.map(decode.string, json.string), [
      decode.map(decode.int, json.int),
    ])
  let nothing = dynamic.properties([])
  use id <- decode.field("id", id)
  use method <- decode.field("method", decode.string)
  use #(tool, arguments) <- decode.optional_field("params", #("", nothing), {
    use tool <- decode.optional_field("name", "", decode.string)
    use arguments <- decode.optional_field("arguments", nothing, decode.dynamic)
    decode.success(#(tool, arguments))
  })
  decode.success(Request(id:, method:, tool:, arguments:))
}

/// Everybody may read what the tools are. A call needs `cookies`.
pub fn answer(
  request: Request,
  site: Site,
  send: airflow.Send,
  cookies: Option(Cookies),
) -> Reply {
  let done = fn(fields) { Reply(outcome_of(request, fields)) }
  let tools = tools.all(site.version)
  case request.method {
    "server/discover" ->
      done([
        #("supportedVersions", json.array([revision], json.string)),
        #("capabilities", json.object([#("tools", json.object([]))])),
        #(
          "serverInfo",
          json.object([
            #("name", json.string("kumoren-airflow")),
            #("version", json.string("1")),
          ]),
        ),
        ..cached()
      ])
    "tools/list" -> done([#("tools", json.array(tools, describe)), ..cached()])
    "tools/call" -> {
      use cookies <- with_key(cookies)
      case list.find(tools, fn(tool) { tool.name == request.tool }) {
        Error(Nil) -> Reply(problem(request, -32_602, "there is no such tool"))
        Ok(tool) ->
          case decode.run(request.arguments, tool.ask) {
            Error(errors) -> done(said(wrong_arguments(errors), True))
            Ok(ask) ->
              case call(site, send, cookies, tool, ask) {
                Ok(text) -> done(said(text, False))
                Error(airflow.NotSignedIn) -> done(said(signed_out, True))
                Error(airflow.Silent) -> done(said(no_answer, True))
                Error(airflow.Refused(status:, text:)) ->
                  done(said(refused(status, text), True))
              }
          }
      }
    }
    _ -> Reply(problem(request, -32_601, "there is no such method"))
  }
}

fn with_key(cookies: Option(Cookies), next: fn(Cookies) -> Reply) -> Reply {
  case cookies {
    Some(cookies) -> next(cookies)
    None -> NoKey
  }
}

fn call(
  site: Site,
  send: airflow.Send,
  cookies: Cookies,
  tool: Tool,
  ask: airflow.Ask,
) -> Result(String, Failure) {
  // Airflow 3 knows a log only as JSON.
  let accept = case tool.answer == answer.Log && site.version == airflow.Two {
    True -> "text/plain"
    False -> "application/json"
  }
  case airflow.ask(site, send, cookies, ask, accept) {
    Ok(#(_, text)) -> Ok(answer.read(tool.answer, text))
    // Airflow 2 says it to whoever signed out, too.
    Error(airflow.Refused(status: 403, text:)) ->
      airflow.check(site, send, cookies)
      |> result.try(fn(_) { Error(airflow.Refused(status: 403, text:)) })
    Error(airflow.Refused(status:, text:)) ->
      Error(airflow.Refused(status:, text:))
    Error(airflow.NotSignedIn) -> Error(airflow.NotSignedIn)
    Error(airflow.Silent) -> Error(airflow.Silent)
  }
}

fn wrong_arguments(errors: List(decode.DecodeError)) -> String {
  let one = fn(error) {
    let decode.DecodeError(expected:, found:, path:) = error
    string.join(path, ".") <> ": expected " <> expected <> ", found " <> found
  }
  "Wrong arguments. " <> string.join(list.map(errors, one), "; ")
}

/// Not a status 401: after one the hub cannot tell whether the call was made.
const signed_out =
  "Nothing was done: the person has signed out of Airflow. It works again after they connect their account of this server in Kumoren."

const no_answer =
  "Airflow gave no usable answer. A change may have happened all the same: look before you repeat it."

fn refused(status: Int, text: String) -> String {
  case status {
    403 -> "Airflow does not let this person do it."
    _ ->
      "Airflow refused it with status " <> int.to_string(status) <> ": " <> text
  }
}

/// The tools change only with this server.
fn cached() -> List(#(String, Json)) {
  [#("ttlMs", json.int(0)), #("cacheScope", json.string("private"))]
}

fn describe(tool: Tool) -> Json {
  json.object([
    #("name", json.string(tool.name)),
    #("description", json.string(tool.description)),
    #("inputSchema", tools.input_schema(tool)),
    #(
      "annotations",
      json.object([#("readOnlyHint", json.bool(tool.only_reads))]),
    ),
  ])
}

fn said(text: String, is_error: Bool) -> List(#(String, Json)) {
  let content =
    json.object([#("type", json.string("text")), #("text", json.string(text))])
  [
    #("content", json.preprocessed_array([content])),
    #("isError", json.bool(is_error)),
  ]
}

fn outcome_of(request: Request, fields: List(#(String, Json))) -> Json {
  let fields = [#("resultType", json.string("complete")), ..fields]
  envelope(request, #("result", json.object(fields)))
}

fn problem(request: Request, code: Int, message: String) -> Json {
  let error =
    json.object([
      #("code", json.int(code)),
      #("message", json.string(message)),
    ])
  envelope(request, #("error", error))
}

fn envelope(request: Request, outcome: #(String, Json)) -> Json {
  json.object([#("jsonrpc", json.string("2.0")), #("id", request.id), outcome])
}
