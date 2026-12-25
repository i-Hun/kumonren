//// The one table of the paths that the hub serves. The router sends a request
//// along it, and `hub/company` checks with it that the callback path of the
//// settings is free.

pub type Route {
  PublicApi(path: List(String))
  WebUi(path: List(String))
  Bookmark(address: String)
  CompanySignIn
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
    [] -> Ok(Bookmark("/app/"))
    ["session", name] -> Ok(Bookmark("/app/c/" <> name))
    ["teams"] -> Ok(Bookmark("/app/teams"))
    ["teams", team] -> Ok(Bookmark("/app/teams/" <> team))
    ["mattermost"] -> Ok(Bookmark("/app/mattermost"))
    ["background"] -> Ok(Bookmark("/app/background"))
    ["login", "company"] | ["login", "background"] -> Ok(CompanySignIn)
    ["connections", "callback", server] -> Ok(ConnectionCallback(server:))
    ["healthz"] -> Ok(Health)
    [".well-known", "jwks.json"] -> Ok(PublicKeys)
    ["internal", "v1", "sandbox-operations", step]
      if step == "admit" || step == "finish"
    -> Ok(SandboxOperation(step:))
    ["internal", "v1", "turns", "claim"] -> Ok(ClaimTurn)
    ["internal", "v1", "turns", id, action] -> Ok(Turn(id:, action:))
    _ -> Error(Nil)
  }
}
