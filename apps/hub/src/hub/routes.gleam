//// The one table of the paths that the hub serves. The router sends a request
//// along it, and `hub/company` checks with it that the callback path of the
//// settings is free.

import gleam/option.{type Option, None, Some}

/// Who serves a path. The method is not looked at here.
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

/// `None` for a path that the hub does not serve.
pub fn find(path: List(String)) -> Option(Route) {
  case path {
    // First, so that no other clause can serve a public route.
    ["api", "v1", ..path] -> Some(PublicApi(path:))
    ["app", ..path] -> Some(WebUi(path:))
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
    | ["session", _, "turns", _, "questions", _] -> Some(Page)
    ["connections", "callback", server] -> Some(ConnectionCallback(server:))
    ["healthz"] -> Some(Health)
    [".well-known", "jwks.json"] -> Some(PublicKeys)
    ["internal", "v1", "sandbox-operations", step]
      if step == "admit" || step == "finish"
    -> Some(SandboxOperation(step:))
    ["internal", "v1", "turns", "claim"] -> Some(ClaimTurn)
    ["internal", "v1", "turns", id, action] -> Some(Turn(id:, action:))
    _ -> None
  }
}
