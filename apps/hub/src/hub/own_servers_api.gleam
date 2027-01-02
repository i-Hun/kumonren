//// A person's own MCP servers in the public API. They are in the scope of that
//// person alone. The hub reads the tools itself, so nobody writes their marks,
//// and a key goes in and never comes out.

import audit
import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type McpTools}
import hub/gateway
import hub/mcp_servers_api.{type Stop}
import hub/own_servers
import hub/record
import hub/reply
import mcp_calls
import mcp_hub
import people.{type Person}
import rights
import wisp.{type Request, type Response}

/// The person's servers, and whether they may add one.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let answer = case context.mcp {
    None -> Ok(shown(False, False, []))
    Some(mcp) -> {
      use allowed <- result.try(may_add(context, mcp, person))
      use servers <- result.map(servers(mcp, person))
      shown(True, allowed, servers)
    }
  }
  either(answer)
}

/// Reads the tools of the server at this address and gives them to the person's
/// agent. The same name once more reads them again.
pub fn put(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let wanted = {
    use url <- decode.field("url", decode.string)
    use header <- decode.optional_field("header", "", decode.string)
    use value <- decode.optional_field("value", "", decode.string)
    decode.success(#(url, string.lowercase(header), value))
  }
  use body <- wisp.require_json(request)
  case decode.run(body, wanted) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(url, header, value)) -> {
      let name = own_servers.name(string.concat(values), person.id)
      case add(context, person, name, url, #(header, value)) {
        Ok(answer) -> answer
        Error(answer) -> answer
      }
    }
  }
}

fn add(
  context: Context,
  person: Person,
  name: String,
  url: String,
  key: #(String, String),
) -> Result(Response, Response) {
  let #(header, value) = key
  let stop = mcp_servers_api.refuse
  use mcp <- result.try(option.to_result(
    context.mcp,
    stop(mcp_servers_api.McpOff),
  ))
  use _ <- result.try(allow(context, mcp, person) |> result.map_error(stop))
  use <- bool.guard(
    !mcp_hub.valid_server_name(name),
    Error(reply.problem("invalid_server_name", 422)),
  )
  use Nil <- result.try(address(context, mcp, person, url))
  use held <- result.try(servers(mcp, person) |> result.map_error(stop))
  use <- bool.guard(
    list.length(held) >= own_servers.limit
      && !list.any(held, fn(server) { server.name == name }),
    Error(reply.problem("too_many_servers", 409)),
  )
  use key <- result.try(case header, value {
    "", "" -> Ok([])
    _, _ ->
      case mcp_hub.valid_header(header) {
        True -> Ok([#(header, value)])
        False -> Error(reply.problem("invalid_header", 422))
      }
  })
  use text <- result.try(
    mcp_calls.read_server(
      url:,
      key:,
      sign_in: None,
      authorities: mcp.authorities,
    )
    |> result.map_error(fn(problem) {
      let why = mcp_calls.server_not_read_to_string(problem)
      mcp_servers_api.explained(
        "server_not_read",
        case mcp_calls.wants_a_key(problem) && key == [] {
          True ->
            why
            <> "; give its key, or, where each person signs in, ask an administrator to add it"
          False -> why
        },
      )
    }),
  )
  use <- bool.guard(
    gateway.hides(text),
    Error(stop(mcp_servers_api.HiddenText)),
  )
  let scope = scope(person)
  let refused = fn(refusal) { stop(mcp_servers_api.Refused(refusal)) }
  use _ <- result.try(
    mcp_hub.publish_server_for(
      mcp.catalog,
      scope:,
      name:,
      body: text,
      audience: mcp_hub.everybody,
      person: person.id,
    )
    |> result.map_error(refused),
  )
  use Nil <- result.try(
    mcp_hub.switch_server(
      mcp.catalog,
      scope:,
      name:,
      to: mcp_hub.on,
      person: person.id,
    )
    |> result.map_error(refused),
  )
  use Nil <- result.map(case key {
    [] -> Ok(Nil)
    _ ->
      mcp_hub.keep_server_key(
        mcp.catalog,
        mcp.keys,
        scope:,
        server: name,
        header:,
        value:,
        person: person.id,
      )
      |> result.replace(Nil)
      |> result.map_error(refused)
  })
  kept(context, person, "mcp.own_server_added", name)
  reply.ok([#("name", json.string(name))], 200)
}

/// Switches one of the person's servers on or off.
pub fn switch(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let name = string.concat(values)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["on"], decode.bool)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(on) -> {
      let answer = {
        use mcp <- result.try(option.to_result(
          context.mcp,
          mcp_servers_api.McpOff,
        ))
        // Switching off is always open.
        use to <- result.try(case on {
          True -> allow(context, mcp, person) |> result.replace(mcp_hub.on)
          False -> Ok(mcp_hub.off)
        })
        use Nil <- result.map(
          mcp_hub.switch_server(
            mcp.catalog,
            scope: scope(person),
            name:,
            to:,
            person: person.id,
          )
          |> result.map_error(mcp_servers_api.Refused),
        )
        kept(context, person, "mcp.own_server_switched", name)
        reply.ok([#("on", json.bool(on))], 200)
      }
      either(answer)
    }
  }
}

fn scope(person: Person) -> String {
  "personal/" <> person.id
}

fn servers(
  mcp: McpTools,
  person: Person,
) -> Result(List(mcp_hub.ScopeServer), Stop) {
  mcp_hub.servers_of(mcp.catalog, mcp.keys, scopes: [scope(person)])
  |> result.map_error(mcp_servers_api.Refused)
}

fn administrator(context: Context, person: Person) -> Result(Bool, Stop) {
  let store = rights.postgres(context.database)
  rights.require_administrator(store, person: person.id)
  |> result.replace(True)
  |> result.try_recover(fn(refusal) {
    use <- bool.guard(refusal == rights.Denied, Ok(False))
    Error(mcp_servers_api.NotAdministrator(refusal))
  })
}

fn may_add(
  context: Context,
  mcp: McpTools,
  person: Person,
) -> Result(Bool, Stop) {
  case mcp.own.open {
    True -> Ok(True)
    False -> administrator(context, person)
  }
}

fn allow(context: Context, mcp: McpTools, person: Person) -> Result(Nil, Stop) {
  use allowed <- result.try(may_add(context, mcp, person))
  case allowed {
    True -> Ok(Nil)
    False -> Error(mcp_servers_api.NotAdministrator(rights.Denied))
  }
}

/// An administrator may add any address for everybody, so also for themselves.
fn address(
  context: Context,
  mcp: McpTools,
  person: Person,
  url: String,
) -> Result(Nil, Response) {
  use trusted <- result.try(
    administrator(context, person)
    |> result.map_error(mcp_servers_api.refuse),
  )
  use <- bool.guard(trusted, Ok(Nil))
  own_servers.check(mcp.own, url)
  |> result.map_error(fn(problem) {
    mcp_servers_api.explained("invalid_url", case problem {
      own_servers.NotHttps -> "the address has to begin with https://"
      own_servers.NotPublic -> "the address is not a public one"
    })
  })
}

fn kept(context: Context, person: Person, action: String, name: String) -> Nil {
  record.keep(
    context,
    record.action(audit.Person(person.id), None, action, name, audit.Done),
  )
}

fn shown(
  configured: Bool,
  allowed: Bool,
  servers: List(mcp_hub.ScopeServer),
) -> Response {
  reply.ok(
    [
      #("configured", json.bool(configured)),
      #("allowed", json.bool(allowed)),
      #("servers", json.array(servers, server_json)),
    ],
    200,
  )
}

fn server_json(server: mcp_hub.ScopeServer) -> Json {
  let url =
    option.then(server.text, fn(text) {
      json.parse(text, decode.at(["url"], decode.string))
      |> option.from_result
    })
  json.object([
    #("name", json.string(server.name)),
    #("url", json.nullable(url, json.string)),
    #("on", json.bool(server.switch == mcp_hub.on)),
  ])
}

fn either(answer: Result(Response, Stop)) -> Response {
  case answer {
    Ok(response) -> response
    Error(stop) -> mcp_servers_api.refuse(stop)
  }
}
