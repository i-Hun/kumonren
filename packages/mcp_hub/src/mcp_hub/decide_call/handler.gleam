//// Slice: whether the gateway may send one MCP request to a server. Everything
//// that is not a plain yes is a no.

import gleam/dynamic/decode
import gleam/json
import gleam/result
import mcp_hub/ports

/// What the gateway asks. The token is the one that it took from the request.
pub type Command {
  Command(servers: List(String), method: String, params: String, token: String)
}

pub type Refusal {
  /// Only a call of a tool can be allowed.
  OtherMethod
  /// Not one server and one tool.
  NotOneTool
  Refused(ports.CallError)
}

pub fn handle(
  calls: ports.Calls(caller),
  command: Command,
) -> Result(Nil, Refusal) {
  use _ <- result.try(case command.method {
    "tools/call" -> Ok(Nil)
    _ -> Error(OtherMethod)
  })
  use server <- result.try(case command.servers {
    [server] -> Ok(server)
    _ -> Error(NotOneTool)
  })
  use tool <- result.try(
    json.parse(command.params, decode.at(["name"], decode.string))
    |> result.replace_error(NotOneTool),
  )
  {
    use caller <- result.try(calls.caller(command.token))
    calls.may_call(caller, server, tool)
  }
  |> result.map_error(Refused)
}
