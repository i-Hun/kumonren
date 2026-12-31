//// The one table of the paths that the hub serves. The router sends a request
//// along it, and `hub/company` checks with it that the callback path of the
//// settings is free.

import gleam/option.{type Option, None, Some}

/// Who serves a path. The method is not looked at here.
pub type Route {
  PublicApi(path: List(String))
  WebUi(path: List(String))
  Bookmark(address: String)
  TeamBookmark(path: List(String))
  CompanySignIn
  /// Where the provider of an MCP server sends the browser of a person back.
  ConnectionCallback(server: String)
  Health
  /// What the company directory sends.
  Scim(path: List(String))
  /// Kumonren as an MCP server, for assistants outside it.
  Mcp
  /// The API that clients of OpenAI speak. Mist serves it, before
  /// the router.
  OpenAi(path: List(String))
  /// Where another program sends an event to a trigger.
  Hook(trigger: String)
  /// Where Microsoft sends what people write to the bot of Teams.
  TeamsActivities
  /// Where WhatsApp posts what was written to the bot.
  WhatsAppWebhook
  /// Where Mattermost posts the press of a button.
  MattermostPress
  PublicKeys
  SandboxOperation(step: String)
  ClaimTurn
  TurnSignals
  Turn(id: String, action: String)
}

/// `None` for a path that the hub does not serve.
pub fn find(path: List(String)) -> Option(Route) {
  case path {
    // First, so that no other clause can serve a public route.
    ["api", "v1", ..path] -> Some(PublicApi(path:))
    ["app", ..path] -> Some(WebUi(path:))
    [] -> Some(Bookmark("/app/"))
    ["session", name] -> Some(Bookmark("/app/c/" <> name))
    ["teams"] -> Some(Bookmark("/app/teams"))
    ["teams", _]
    | ["teams", _, "conversations", "new"]
    | ["teams", _, "conversations", "c", _]
    | ["teams", _, "board", _]
    | ["teams", _, "wiki", _]
    | ["t", _, _] -> Some(TeamBookmark(path:))
    ["teams", _, area]
      if area == "conversations"
      || area == "board"
      || area == "agents"
      || area == "skills"
      || area == "wiki"
      || area == "schedules"
      || area == "spend"
      || area == "members"
    -> Some(TeamBookmark(path:))
    ["teams", _, kind, _]
      | ["teams", _, kind, _, "propose"]
      | ["teams", _, kind, _, "versions", _]
      if kind == "agents" || kind == "skills"
    -> Some(TeamBookmark(path:))
    ["mattermost"] -> Some(Bookmark("/app/mattermost"))
    ["background"] -> Some(Bookmark("/app/background"))
    ["login", "company"] | ["login", "background"] | ["login", "terminal"] ->
      Some(CompanySignIn)
    ["connections", "callback", server] -> Some(ConnectionCallback(server:))
    ["healthz"] -> Some(Health)
    ["scim", "v2", ..path] -> Some(Scim(path:))
    ["mcp"] -> Some(Mcp)
    ["v1", ..path] -> Some(OpenAi(path:))
    ["hooks", trigger] -> Some(Hook(trigger:))
    ["webhooks", "teams"] -> Some(TeamsActivities)
    ["webhooks", "whatsapp"] -> Some(WhatsAppWebhook)
    ["webhooks", "mattermost"] -> Some(MattermostPress)
    [".well-known", "jwks.json"] -> Some(PublicKeys)
    ["internal", "v1", "sandbox-operations", step]
      if step == "admit"
      || step == "withdraw"
      || step == "finish"
      || step == "denied"
      || step == "allowed"
      || step == "keyed-get"
      || step == "keyed-target"
      || step == "keyed-resume"
    -> Some(SandboxOperation(step:))
    ["internal", "v1", "turns", "claim"] -> Some(ClaimTurn)
    ["internal", "v1", "turns", "signals"] -> Some(TurnSignals)
    ["internal", "v1", "turns", id, action] -> Some(Turn(id:, action:))
    _ -> None
  }
}
