//// Slice: whether the gateway may send one MCP request to a server. Everything
//// that is not a plain yes is a no. The key of a server leaves the vault here
//// and nowhere else.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog
import mcp_hub/offered
import mcp_hub/ports
import mcp_hub/vault

/// What the gateway asks. The token is the one that it took from the request.
pub type Command {
  Command(
    servers: List(String),
    method: String,
    params: String,
    token: String,
    /// The address to which the gateway will send, by the name of a server.
    routes: List(#(String, String)),
  )
}

/// Why the gateway may not send the request.
pub type Refusal {
  /// Only a call of a tool can be allowed.
  OtherMethod
  /// Not one server and one tool.
  NotOneTool
  Caller(ports.CallError)
  Offer(offered.Refusal)
  /// The gateway has not read the new address of the server yet.
  Moved(server: String)
  /// No person has said yes to this call, or their yes is used up.
  NeedsYes
  /// There is a key and it may not go to the server as it is now.
  NoKey(problem: String)
}

/// A yes with the header that holds the key of the server, if it has one.
pub fn handle(
  calls: ports.Calls,
  command: Command,
) -> Result(Option(#(String, String)), Refusal) {
  use _ <- result.try(case command.method {
    "tools/call" -> Ok(Nil)
    _ -> Error(OtherMethod)
  })
  use name <- result.try(case command.servers {
    [name] -> Ok(name)
    _ -> Error(NotOneTool)
  })
  use tool_name <- result.try(
    json.parse(command.params, decode.at(["name"], decode.string))
    |> result.replace_error(NotOneTool),
  )
  use scopes <- result.try(
    calls.scopes(command.token) |> result.map_error(Caller),
  )
  use #(server, tool) <- result.try(
    offered.tool(calls.catalog, scopes, name, tool_name)
    |> result.map_error(Offer),
  )
  use <- bool.guard(
    list.key_find(command.routes, name) != Ok(server.url),
    Error(Moved(name)),
  )
  use key <- result.try(key(calls, name, server))
  // Last: after a yes that is used up nothing may refuse the call.
  use approval <- result.try(
    calls.approve(
      command.token,
      catalog.reference(name, tool_name),
      command.params,
      tool.mode,
    )
    |> result.map_error(Caller),
  )
  case approval {
    ports.Approved -> Ok(key)
    ports.NotApproved -> Error(NeedsYes)
  }
}

fn key(
  calls: ports.Calls,
  name: String,
  server: catalog.Server,
) -> Result(Option(#(String, String)), Refusal) {
  use sealed <- result.try(
    calls.keys.find(name)
    |> result.map_error(fn(error) { Offer(offered.Store(error)) }),
  )
  case sealed {
    None -> Ok(None)
    Some(sealed) -> {
      let no = fn(why) { NoKey("the key of server " <> name <> " " <> why) }
      use <- bool.guard(
        sealed.url != server.url,
        Error(no("is for another address")),
      )
      // The gateway has greeted this server already, without the key.
      use <- bool.guard(
        server.protocol == catalog.WithSession,
        Error(no("cannot be sent with a session")),
      )
      vault.open(calls.keys.vault, sealed)
      |> result.map(fn(value) { Some(#(sealed.header, value)) })
      |> result.replace_error(no("does not open"))
    }
  }
}
