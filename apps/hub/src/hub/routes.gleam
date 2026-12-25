//// The one table of the paths that the hub serves. The router sends a request
//// along it, and `hub/company` checks with it that the callback path of the
//// settings is free.

pub type Route {
  PublicApi(path: List(String))
  WebUi(path: List(String))
  /// A page of `hub/ui`.
  Page
  /// Where the provider of an MCP server sends the browser of a person back.
  ConnectionCallback(server: String)
  Health
  PublicKeys
  SandboxOperation(step: String)
  ClaimTurn
  Turn(id: String, action: String)
}

pub fn find(path: List(String)) -> Result(Route, Nil) {
  case path {
    // First, so that no other clause can serve a public route.
    ["api", "v1", ..path] -> Ok(PublicApi(path:))
    ["app", ..path] -> Ok(WebUi(path:))
    []
    | ["login"]
    | ["login", "company"]
    | ["login", "accounts"]
    | ["login", "background"]
    | ["logout"]
    | ["ask"]
    | ["style.css"]
    | ["mattermost"]
    | ["background"]
    | ["teams"]
    | ["teams", _]
    | ["session", _]
    | ["session", _, "turns", _, "stop"]
    | ["session", _, "turns", _, "approvals", _]
    | ["session", _, "turns", _, "questions", _] -> Ok(Page)
    ["connections", "callback", server] -> Ok(ConnectionCallback(server:))
    ["healthz"] -> Ok(Health)
    [".well-known", "jwks.json"] -> Ok(PublicKeys)
    ["internal", "v1", "sandbox-operations", step]
      if step == "admit" || step == "withdraw" || step == "finish"
    -> Ok(SandboxOperation(step:))
    ["internal", "v1", "turns", "claim"] -> Ok(ClaimTurn)
    ["internal", "v1", "turns", id, action] -> Ok(Turn(id:, action:))
    _ -> Error(Nil)
  }
}
